using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

// Use the same Vulkan submission guard as the other installed-scene checks.
internal sealed partial class LiveArea
{
    internal static void CheckNuiSubmission(VkBackend vk, InstalledScene scene, NuklearContext owner, bool populated)
    {
        var before = GuiTotals();
        long frames = NuiFlush.StandaloneFrames, commands = NuiFlush.StandaloneCommands;
        nuint queued = owner.Queued;
        if (!NuiFlush.StandaloneLive || !VkTextures.Resident(owner.Atlas) ||
            (queued != 0) != populated || GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0)
            throw new InvalidOperationException("Unexpected NUI input before the preview.");

        // PrePresent runs NuiFlush before SeamDraw partitions the native layers.
        // WaitSubmitted also submits the command lists held for this screen.
        AlloyRenderer.RecordPreview(vk, scene, false, 0f);
        if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.HostFrameHeld || vk.Faults != 0)
            throw new InvalidOperationException("The offscreen NUI frame did not complete.");
        FrameRegistry.Global.Run(FramePhase.PostPresent);
        var after = GuiTotals();
        long recorded = NuiFlush.StandaloneCommands - commands;
        int layers = NuiFlush.StandaloneLayers;
        long draws = after.Draws - before.Draws, submits = after.Submits - before.Submits;
        Console.WriteLine($"NUI frame queue={queued}->{owner.Queued} commands={recorded} layers={layers} " +
            $"guiDraws={draws} submits={submits} atlasBytes={VkTextures.Bytes(owner.Atlas)}");
        // This preview has only a world view and the native JUI. Every GUI
        // draw must belong to the supplied queue, including on its empty turn.
        if (!NuiFlush.StandaloneLive || NuiFlush.StandaloneFrames != frames + 1 ||
            (populated ? layers <= 0 || recorded < layers : layers != 0 || recorded != 0) ||
            submits != 1 || draws != recorded || owner.Queued != 0 || !VkTextures.Resident(owner.Atlas) ||
            GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 || AlloyGate.Failed || vk.Faults != 0)
            throw new InvalidOperationException($"NUI recording or submission failed. {NuiFlush.Stats()} {GuiPassVk.Stats()}");
    }
}

internal static class NuiInputCheck
{
    private const string Lib = NuklearContext.Library;
    [StructLayout(LayoutKind.Sequential)]
    private struct Bounds { public float X, Y, W, H; }

    [DllImport(Lib)] private static extern void nk_input_begin(nint context);
    [DllImport(Lib)] private static extern void nk_input_end(nint context);
    [DllImport(Lib)] private static extern int nk_begin_titled(nint context,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string name, [MarshalAs(UnmanagedType.LPUTF8Str)] string title,
        Bounds bounds, uint flags);
    [DllImport(Lib)] private static extern void nk_layout_row_dynamic(nint context, float height, int columns);
    [DllImport(Lib)] private static extern void nk_label(nint context, [MarshalAs(UnmanagedType.LPUTF8Str)] string value, uint alignment);
    [DllImport(Lib)] private static extern void nk_end(nint context);

    private static void QueueLabel(nint ctx, JsonElement jui)
    {
        var root = jui.GetProperty("root");
        var children = root.GetProperty("children");
        if (root.GetProperty("type").GetString() != "col" || children.GetArrayLength() != 1 ||
            children[0].GetProperty("type").GetString() != "label")
            throw new InvalidDataException("Expected the resource-backed grandchild from the local NUI module.");
        var geometry = jui.GetProperty("geometry");
        Bounds bounds = new() {
            X = geometry.GetProperty("x").GetSingle(), Y = geometry.GetProperty("y").GetSingle(),
            W = geometry.GetProperty("w").GetSingle(), H = geometry.GetProperty("h").GetSingle()
        };
        var title = jui.GetProperty("title").GetString() ?? throw new InvalidDataException("Missing NUI title.");
        var label = children[0].GetProperty("value").GetString() ?? throw new InvalidDataException("Missing NUI text.");
        const uint Border = 1, Title = 64, TextLeft = 0x11;
        nk_input_begin(ctx);
        nk_input_end(ctx);
        bool open = nk_begin_titled(ctx, "JsonWindow::grandchild", title, bounds, Border | Title) != 0;
        try
        {
            if (!open) throw new InvalidOperationException("Expected a visible native NUI resource.");
            nk_layout_row_dynamic(ctx, children[0].GetProperty("height").GetSingle(), 1);
            nk_label(ctx, label, TextLeft);
        }
        finally { nk_end(ctx); }
    }

    private static void CheckRefusal(ExtenderLog log, byte[] font, float size)
    {
        try { using var rejected = new NuklearContext(log, font, size); }
        catch (ArgumentException) { return; }
        throw new InvalidOperationException("Invalid NUI font input accepted.");
    }

    private static void RejectOtherOwner(NuklearContext other)
    {
        bool duplicate = false, stale = false;
        try { other.Bind(); }
        catch (InvalidOperationException) { duplicate = true; }
        try { NuiFlush.UnbindStandalone(other.Live.Context); }
        catch (InvalidOperationException) { stale = true; }
        if (!duplicate || !stale || !NuiFlush.StandaloneLive)
            throw new InvalidOperationException("Another NUI context could replace or release the active one.");
    }

    internal static string Run(string juiPath, string keyPath)
    {
        using var resources = new CX.MdlCheck.KeyBif(keyPath);
        using var jui = JsonDocument.Parse(File.ReadAllBytes(juiPath));
        using var ttf = typeof(Program).Assembly.GetManifestResourceStream("DejaVuSans")
            ?? throw new InvalidDataException("Missing the packaged UI font.");
        byte[] font = new byte[checked((int)ttf.Length)];
        ttf.ReadExactly(font);
        int policyRuns = 0;
        var log = new ExtenderLog { Tap = line => {
            if (line.Contains("NuiWindows: 'grandchild' background ", StringComparison.Ordinal)) policyRuns++;
            Console.Error.WriteLine(line);
        } };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            using var scene = new InstalledScene(resources, "plc_x0_jar", log);
            TexRegistry.StartPreview(scene);
            PresentTarget.Ensure(1280, 800);
            WindowInputs.Publish(1f, 0f);
            if (!GuiPass.Capturing || !GuiPass.Screen(out int w, out int h) || w != 1280 || h != 800)
                throw new InvalidOperationException("Expected the real standalone GUI target.");
            CheckRefusal(log, [], 16f);
            CheckRefusal(log, font, float.NaN);
            CheckRefusal(log, font, 0f);
            var layout = NuklearContext.NativeLayout;
            Console.WriteLine($"Nuklear size=0x{layout.ContextSize:x} count=0x{layout.Count:x} offset=0x{layout.Offset:x} " +
                $"window.next=0x{layout.Next:x} hidden=0x{layout.Hidden:x}");
            using var first = new NuklearContext(log, font, 16f);
            using var second = new NuklearContext(log, font, 16f);
            // The server names this window grandchild. Exercise the actual
            // window and command layout, not just the context offsets.
            string priorProbe = NuiKnobs.PolicyProbe.V;
            try
            {
                NuiKnobs.PolicyProbe.V = "nui.grandchild.background=0.75";
                VerifyOwners(vk, scene, jui, first, second);
            }
            finally { NuiKnobs.PolicyProbe.V = priorProbe; }
            if (policyRuns != 2) throw new InvalidOperationException($"Expected two CX window policy runs, got {policyRuns}.");
        }
        finally { AlloyRenderer.ClosePreview(); }
        if (AlloyDevice.VulkanMade != null || GuiPass.Capturing || GuiPassVk.Stats().Length != 0 ||
            NuiFlush.StandaloneLive || FrameDelta.Ready)
            throw new InvalidOperationException("The NUI preview retained its device or window.");
        return "NUI verified for two native owners with CX window policy, a submitted resource label and an empty frame each.";
    }

    private static void VerifyOwners(VkBackend vk, InstalledScene scene, JsonDocument jui,
                                     NuklearContext first, NuklearContext second)
    {
        foreach (var owner in new[] { first, second })
        {
            uint atlas = owner.Atlas;
            if (owner.Queued != 0 || NuiFlush.StandaloneLive)
                throw new InvalidOperationException("Inherited a NUI owner or commands.");
            owner.Bind();
            if (owner == first) RejectOtherOwner(second);
            QueueLabel(owner.Live.Context, jui.RootElement);
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: false);
            owner.Dispose();
            if (VkTextures.Has(atlas) || owner.Queued != 0 || vk.Faults != 0 || NuiFlush.StandaloneLive ||
                NuiFlush.StandaloneFrames != 0 || NuiFlush.StandaloneCommands != 0 || NuiFlush.StandaloneLayers != 0)
                throw new InvalidOperationException($"NUI retained a released context or texture. {NuiFlush.Stats()}");
            try { _ = owner.Live; }
            catch (ObjectDisposedException) { continue; }
            throw new InvalidOperationException("Released NUI context still accessible.");
        }
    }
}
