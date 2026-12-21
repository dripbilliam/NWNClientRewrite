using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Alloy;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// Checks the input side only. Do not convert, clear or submit a layer in the
// check. NuiFlush owns all three operations once the recorder is available.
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
        bool open = nk_begin_titled(ctx, "JsonWindow::godot_nui_jui", title, bounds, Border | Title) != 0;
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

    internal static string Run(string juiPath)
    {
        using var jui = JsonDocument.Parse(File.ReadAllBytes(juiPath));
        using var ttf = typeof(Program).Assembly.GetManifestResourceStream("DejaVuSans")
            ?? throw new InvalidDataException("Missing the packaged UI font.");
        byte[] font = new byte[checked((int)ttf.Length)];
        ttf.ReadExactly(font);
        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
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
            for (int i = 0; i < 2; i++)
            {
                var owner = new NuklearContext(log, font, 16f);
                uint atlas = owner.Atlas;
                using (owner)
                {
                    if (owner.Queued != 0) throw new InvalidOperationException("Inherited NUI commands.");
                    QueueLabel(owner.Live.Context, jui.RootElement);
                    if (owner.Queued == 0 || !VkTextures.Resident(atlas))
                        throw new InvalidOperationException("Missing native NUI commands or texture.");
                    Console.WriteLine($"NUI source {i + 1} queue={owner.Queued} atlasBytes={VkTextures.Bytes(atlas)} " +
                        $"gui={GuiPass.Capturing} RspShim={RspShim.Armed} layers={GuiCapture.LayerN} {NuiFlush.Stats()}");
                }
                owner.Dispose();
                if (VkTextures.Has(atlas) || owner.Queued != 0 || vk.Faults != 0)
                    throw new InvalidOperationException($"NUI after release: atlas={VkTextures.Has(atlas)} queue={owner.Queued} faults={vk.Faults}.");
                try { _ = owner.Live; }
                catch (ObjectDisposedException) { continue; }
                throw new InvalidOperationException("Released NUI context still accessible.");
            }
            bool symbols = SymbolMap.Require(log, "NUI inputs", SymbolMap.NkSdlRender, SymbolMap.Nuklear, SymbolMap.NkConvert);
            bool offsets = EngineLayout.Require(log, "NUI inputs", "NkContext", "NkWindow");
            return $"NUI input lifetime checked. Original game symbols={symbols}, layout={offsets}. {NuiFlush.Stats()}";
        }
        finally { AlloyRenderer.ClosePreview(); }
    }
}
