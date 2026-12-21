using static NWNAnalog.AlloyHost.Nuklear;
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
    private static (Bounds Button, string? Click) Queue(nint ctx, string id, JsonElement layout,
                                                        int x, int y, bool down)
    {
        var root = layout.GetProperty("root");
        var geometry = layout.GetProperty("geometry");
        if (root.GetProperty("type").GetString() != "col") throw new InvalidDataException("Unexpected NUI layout.");
        Bounds bounds = new() {
            X = geometry.GetProperty("x").GetSingle(), Y = geometry.GetProperty("y").GetSingle(),
            W = geometry.GetProperty("w").GetSingle(), H = geometry.GetProperty("h").GetSingle()
        };
        string title = layout.GetProperty("title").GetString() ?? throw new InvalidDataException("Missing NUI title.");
        nk_input_begin(ctx);
        nk_input_motion(ctx, x, y);
        nk_input_button(ctx, Left, x, y, down ? 1 : 0);
        nk_input_end(ctx);
        Bounds button = default;
        string? click = null;
        bool open = nk_begin_titled(ctx, "JsonWindow::" + id, title, bounds, Border | Title) != 0;
        try
        {
            if (!open) throw new InvalidOperationException("Expected a visible native NUI resource.");
            nint window = nk_window_find(ctx, "JsonWindow::" + id);
            int ordinal = 0;
            foreach (var child in root.GetProperty("children").EnumerateArray())
            {
                // The immutable columns in these resources have no list rows.
                // Use their position within this exact native window as identity.
                ordinal++;
                string element = child.TryGetProperty("id", out var key) ? key.GetString()! : "";
                nk_layout_row_dynamic(ctx, child.GetProperty("height").GetSingle(), 1);
                if (element == "third") button = nk_widget_bounds(ctx);
                if (!NuiService.RenderStandalone(ctx, window, ordinal, -1, false, false,
                    System.Text.Encoding.UTF8.GetBytes(element), [], () =>
                    {
                        switch (child.GetProperty("type").GetString())
                        {
                            case "label":
                                nk_label(ctx, child.GetProperty("value").GetString()!, TextLeft);
                                break;
                            case "button":
                                if (nk_button_label(ctx, child.GetProperty("label").GetString()!) != 0)
                                {
                                    if (click != null) throw new InvalidOperationException("Two buttons accepted one press.");
                                    click = element;
                                }
                                break;
                            default:
                                throw new InvalidDataException("Unexpected widget in the installed NUI child.");
                        }
                    }))
                    throw new InvalidOperationException("CX skipped a visible widget.");
            }
        }
        finally { nk_end(ctx); }
        return (button, click);
    }

    private static void CheckButton(VkBackend vk, InstalledScene scene, NuklearContext owner, JsonElement child)
    {
        var ctx = owner.Live.Context;
        string id = child.GetProperty("id").GetString()!;
        var layout = child.GetProperty("layout");
        var prior = NuiService.Activity.Drawn;
        var (b, initial) = Queue(ctx, id, layout, 0, 0, false);
        LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
        if (initial != null || b.W <= 0 || b.H <= 0)
            throw new InvalidOperationException("No unique native child button.");
        int x = (int)(b.X + b.W / 2), y = (int)(b.Y + b.H / 2);
        int clicks = 0;
        NuiHitTest.WatchTopWindow();
        foreach (bool down in new[] { false, true, true, false, false })
        {
            var (_, click) = Queue(ctx, id, layout, x, y, down);
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
            if (click == null) continue;
            if (click != "third") throw new InvalidOperationException("Nuklear activated the wrong button.");
            clicks++;
        }
        bool hit = NuiHitTest.TryGet(out var current);
        Console.WriteLine($"NUI input window={id} third={clicks} widgets={NuiService.Activity.Drawn - prior} " +
            $"counting={NuiService.Activity.Counting} hitArmed={NuiHitTest.Armed} hit={hit} row={current.Row}");
        if (clicks != 1) throw new InvalidOperationException($"NUI child activated {clicks} times.");
        if (!NuiService.Activity.Counting || !NuiHitTest.Armed || NuiService.Activity.Drawn - prior != 18 ||
            !hit || current.Window != nk_window_find(ctx, "JsonWindow::" + id) || current.Element != 2 ||
            current.Row != -1 || !current.Token().SequenceEqual("third"u8) || !current.Contains(x, y))
            throw new InvalidOperationException("CX did not publish the hovered server button.");
    }

    private static Bounds CheckWidgetLifetime(VkBackend vk, InstalledScene scene, NuklearContext owner, JsonElement child,
                                              Bounds? hover = null, bool priorHit = false)
    {
        nint ctx = owner.Live.Context;
        string name = "JsonWindow::" + child.GetProperty("id").GetString();
        var layout = child.GetProperty("layout");
        string title = layout.GetProperty("title").GetString()!;
        var geometry = layout.GetProperty("geometry");
        var bounds = new Bounds {
            X = geometry.GetProperty("x").GetSingle(), Y = geometry.GetProperty("y").GetSingle(),
            W = geometry.GetProperty("w").GetSingle(), H = geometry.GetProperty("h").GetSingle()
        };
        string label = layout.GetProperty("root").GetProperty("children")[0].GetProperty("value").GetString()!;
        nk_input_begin(ctx);
        Bounds failed = default;
        nk_input_motion(ctx, hover is {} r ? (int)(r.X + r.W / 2) : 0, hover is {} s ? (int)(s.Y + s.H / 2) : 0);
        nk_input_end(ctx);
        bool visible = nk_begin_titled(ctx, name, title, bounds, Border | Title) != 0;
        try
        {
            if (!visible) throw new InvalidOperationException("Missing NUI lifetime window.");
            nint window = nk_window_find(ctx, name);
            RustHost.NuiWidgetStatus(out _, out _, out _);
            nk_layout_space_begin(ctx, Static, bounds.H, priorHit ? 4 : 3);
            try
            {
                // Push the label below the current clip and require the real CX cull.
                nk_layout_space_push(ctx, new Bounds { X = 0, Y = 2 * bounds.H, W = 200, H = 35 });
                if (NuiService.RenderStandalone(ctx, window, 1, -1, false, false, [], [],
                        () => throw new InvalidOperationException("CX ran a clipped label.")))
                    throw new InvalidOperationException("CX did not cull the clipped label.");
                var overlap = new Bounds { X = 0, Y = 0, W = 200, H = 35 };
                if (priorHit)
                {
                    var button = layout.GetProperty("root").GetProperty("children")[1];
                    nk_layout_space_push(ctx, overlap);
                    if (!NuiService.RenderStandalone(ctx, window, 2, -1, false, false,
                            System.Text.Encoding.UTF8.GetBytes(button.GetProperty("id").GetString()!), [],
                            () => nk_button_label(ctx, button.GetProperty("label").GetString()!)))
                        throw new InvalidOperationException("CX rejected the button under the failing label.");
                }
                nk_layout_space_push(ctx, overlap);
                failed = nk_widget_bounds(ctx);
                if (hover.HasValue && (!NuiHitTest.OverCurrent(ctx) || !NuiHitTest.Pointer(ctx, out float x, out float y) ||
                    !NuiHitTest.Contains(failed.X, failed.Y, failed.W, failed.H, x, y)))
                    throw new InvalidOperationException("The failing widget did not have the pointer.");
                var failure = new InvalidDataException("Widget body failed.");
                bool refused = false, propagated = false;
                try
                {
                    NuiService.RenderStandalone(ctx, window, 1, -1, false, false, [], [], () => {
                        try { owner.Dispose(); }
                        catch (InvalidOperationException) { refused = true; }
                        throw failure;
                    });
                }
                catch (InvalidDataException ex) when (ReferenceEquals(ex, failure)) { propagated = true; }
                if (!refused || !propagated || owner.Live.Context != ctx || !VkTextures.Resident(owner.Atlas))
                    throw new InvalidOperationException("A widget lost its context or callback failure.");
                nk_layout_space_push(ctx, new Bounds { X = 0, Y = 35, W = 250, H = 35 });
                if (!NuiService.RenderStandalone(ctx, window, 1, -1, false, false, [], [],
                        () => nk_label(ctx, label, TextLeft)))
                    throw new InvalidOperationException("CX rejected the next visible label.");
                RustHost.NuiWidgetStatus(out bool active, out long skipped, out long seen);
                if (!active || skipped != 1 || seen != (priorHit ? 4 : 3))
                    throw new InvalidOperationException($"Unexpected widget activity {active} {skipped}/{seen}.");
            }
            finally { nk_layout_space_end(ctx); }
        }
        finally { nk_end(ctx); }
        LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
        bool hit = NuiHitTest.TryGet(out var candidate);
        if (hit != priorHit || hit && (candidate.Element != 2 || !candidate.Token().SequenceEqual("third"u8)))
            throw new InvalidOperationException($"Incorrect post-failure hit. Expected prior={priorHit}, got {candidate.Element}.");
        Console.WriteLine($"NUI input cull=1 callback-error=propagated busy-release=refused visible-retry=drawn " +
            $"hover-failure={hover.HasValue} prior={priorHit} published={hit} element={candidate.Element}");
        return failed;
    }

    // Probe the unmodified service boundary with a resource-backed window.
    // No policy writes here. CX alone owns registration, updates and release.
    private static void CheckPolicyInput(JsonDocument jui)
    {
        const string id = "grandchild";
        const string key = "nui.grandchild.opacity";
        var window = System.Text.Json.Nodes.JsonNode.Parse(jui.RootElement.GetRawText())!.AsObject();
        window["cx"] = System.Text.Json.Nodes.JsonNode.Parse(
            """{"opacity":0.85,"background":{"bind":"panel_bg"},"cardstyle":1}""");
        string json = window.ToJsonString();
        var plan = CxTranslate.Translate(id, json);
        var control = CxTranslate.Translate("", """{"cx_policy":{"bind":"panel_policy"}}""");
        bool held = ServerPolicy.TryGet(key, out _);
        bool capability = Capabilities.Collect("0").Any(p => p.Name == "cx_cap_policy");
        Console.WriteLine($"NUI input policy sets={plan.Sets.Count} refusals={plan.Refused.Count} " +
            $"headless={control.Headless} armed={RustHost.NuiCxArmed} announced={capability} held={held}");
        if (plan.Headless || !control.Headless || control.PayloadBind != "panel_policy" ||
            !plan.Sets.Exists(s => s.Key == key && s.Value == "0.85") ||
            !plan.Sets.Exists(s => s.Key == "nui.grandchild.background" && s.Bind == "panel_bg") ||
            plan.Refused.Count != 1)
            throw new InvalidDataException("CX did not recognize the window policy inputs.");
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

    internal static string Run(string juiPath, string keyPath, string childPath)
    {
        using var resources = new CX.MdlCheck.KeyBif(keyPath);
        using var child = JsonDocument.Parse(File.ReadAllBytes(childPath));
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
                VerifyOwners(vk, scene, jui, child, first, second);
            }
            finally { NuiKnobs.PolicyProbe.V = priorProbe; }
            if (policyRuns != 2) throw new InvalidOperationException($"Expected two CX window policy runs, got {policyRuns}.");
        }
        finally { AlloyRenderer.ClosePreview(); }
        if (AlloyDevice.VulkanMade != null || GuiPass.Capturing || GuiPassVk.Stats().Length != 0 ||
            NuiFlush.StandaloneLive || FrameDelta.Ready)
            throw new InvalidOperationException("The NUI preview retained its device or window.");
        return "NUI verified for two native owners with CX window policy, widget hits, one native button press, a submitted resource label and an empty frame each.";
    }

    private static void VerifyOwners(VkBackend vk, InstalledScene scene, JsonDocument jui, JsonDocument child,
                                     NuklearContext first, NuklearContext second)
    {
        foreach (var owner in new[] { first, second })
        {
            uint atlas = owner.Atlas;
            if (owner.Queued != 0 || NuiFlush.StandaloneLive)
                throw new InvalidOperationException("Inherited a NUI owner or commands.");
            owner.Bind();
            if (owner == first) RejectOtherOwner(second);
            CheckPolicyInput(jui);
            var failed = CheckWidgetLifetime(vk, scene, owner, child.RootElement);
            CheckWidgetLifetime(vk, scene, owner, child.RootElement, failed);
            CheckWidgetLifetime(vk, scene, owner, child.RootElement, failed, priorHit: true);
            CheckButton(vk, scene, owner, child.RootElement);
            Queue(owner.Live.Context, "grandchild", jui.RootElement, 0, 0, false);
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
            if (NuiHitTest.TryGet(out _) || !NuiHitTest.TakeWindowGone())
                throw new InvalidOperationException("CX retained the previous window or pointer hit.");
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: false);
            owner.Dispose();
            if (NuiService.Activity.Counting || NuiHitTest.Armed || NuiHitTest.TryGet(out _) ||
                VkTextures.Has(atlas) || owner.Queued != 0 || vk.Faults != 0 || NuiFlush.StandaloneLive ||
                NuiFlush.StandaloneFrames != 0 || NuiFlush.StandaloneCommands != 0 || NuiFlush.StandaloneLayers != 0)
                throw new InvalidOperationException($"NUI retained a released context or texture. {NuiFlush.Stats()}");
            try { _ = owner.Live; }
            catch (ObjectDisposedException) { continue; }
            throw new InvalidOperationException("Released NUI context still accessible.");
        }
    }
}
