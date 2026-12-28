using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using CX.Alloy;
using CX.Engine;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class WindowColorCheck
{
    private static Action? _observe;

    internal static void Register(ExtenderLog log)
    {
        if (string.IsNullOrEmpty(Environment.GetEnvironmentVariable("NWNANALOG_CHECK_CHILD"))) return;
        if (!FrameRegistry.Global.Register(FramePhase.PrePresent, 8, () => _observe?.Invoke(),
                "observe queued NUI text", log))
            throw new InvalidOperationException("Cannot observe CX text after NuiFlush.");
    }

    // Observe the actual indexed atlas stream between the recorder and the seam.
    private static (int Count, float Height, int Indices) Sample(int atlas)
    {
        var vertices = GuiCapture.Vtx.AsSpan(0, GuiCapture.VtxN);
        var seen = new HashSet<int>();
        int indices = 0;
        float top = float.PositiveInfinity, bottom = float.NegativeInfinity;
        foreach (var d in GuiCapture.Draws.AsSpan(0, GuiCapture.DrawN))
        {
            if (!d.Stream || !d.Indexed || d.Format != GuiStream.FmtNuklear || d.Tex != atlas ||
                !GuiStream.Layout(d.Format, d.Stride, out var offset)) continue;
            indices += d.Count;
            foreach (var index in GuiCapture.Idx.AsSpan(checked((int)(d.Offset / 2)), d.Count))
            {
                int start = (d.BaseVertex + index) * d.Stride;
                var v = vertices.Slice(start, d.Stride);
                uint rgba = BitConverter.ToUInt32(v[offset.Color..]);
                if ((rgba & 0xffffff) != 0xebce87 || (rgba >> 24) == 0 || !seen.Add(start)) continue;
                float y = BitConverter.ToSingle(v[(offset.Pos + 4)..]);
                top = Math.Min(top, y);
                bottom = Math.Max(bottom, y);
            }
        }
        return (seen.Count, seen.Count == 0 ? 0 : bottom - top, indices);
    }

    internal static void Run(NuklearContext.Inputs input, ServerNuiBody body, string path,
        string replacement, Func<bool> draw, Action present)
    {
        var document = body.Document;
        var root = document.Layout.GetProperty("root");
        var caption = document.ReadBinding("caption");
        var name = document.ReadBinding("name");
        var echo = document.ReadBinding("echo").GetString();
        var previous = StandaloneCodepage.Active;
        var policy = NuiKnobs.ColorTokens;
        var fields = NuiColorInput.Read(input, out var font);
        var measure = new TextMeasure(font.UserData, font.Height, (NkFontTextWidthFn)fields.Width);
        if (!policy.V || policy.Enforced || NuiColorInput.cxrs_nui_color_detach(input.Context + 1) != 0)
            throw new InvalidDataException("Unexpected NUI text policy or owner.");
        var sample = File.ReadAllBytes(Path.Combine(Path.GetDirectoryName(path)!, "color.bin"));
        using var update = JsonDocument.Parse(replacement);
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var page = notes.RootElement.GetProperty("single").Deserialize<int[]>()!;
        WindowInputs.SetCodepage(page);
        bool replaced = false;
        try
        {
            const string message = "GODOT_FLOAT_ACK";
            var tagged = WindowInputs.Decode(sample);
            if (tagged != "<c\u2021\u00ce\u00eb>" + message + "</c>")
                throw new InvalidDataException("Unexpected installed color token or code page.");
            var utf8 = Encoding.UTF8.GetBytes(tagged);
            float visible = measure.Of("GODOT_FLOAT_ACK"u8), actual = measure.Of(utf8);
            document.Update("name", JsonSerializer.SerializeToElement(tagged));
            var edit = Visit();
            document.Update("caption", JsonSerializer.SerializeToElement(tagged));
            var label = Visit();
            if (!policy.Enforce("0")) throw new InvalidDataException("Server text setting refused.");
            float literal;
            try
            {
                literal = measure.Of(utf8);
                var disabled = Visit();
                Console.WriteLine($"CX color font={actual}/{visible} raw={literal} edit={edit.Count} label={label.Count} off={disabled.Count}");
                if (actual != visible || literal <= visible || edit.Count != 0 || label.Count != 4 * message.Length ||
                    disabled.Count != 0 || document.ReadBinding("echo").GetString() != echo ||
                    document.ReadBinding("name").GetString() != tagged)
                    throw new InvalidDataException("CX color width, label, editor or policy disagreed.");
            }
            finally { policy.Release(); }
            if (measure.Of(utf8) != visible || Visit().Count != label.Count)
                throw new InvalidDataException("CX did not restore the NUI text setting.");

            // Without a code page 0x87 cannot match U+2021. This transition
            // needs the real nk_clear to drop the previous frame's mapping.
            WindowInputs.ReleaseLanguage();
            if (measure.Of(utf8) <= visible || Visit().Count != 0)
                throw new InvalidDataException("CX retained the previous frame's code page.");
            WindowInputs.SetCodepage(page);
            if (Visit().Count != label.Count) throw new InvalidDataException("CX lost the new code page.");

            // Isolate the original editor at full width to count literal tag characters.
            var editor = root.GetProperty("children")[5].GetProperty("children")[0];
            if (editor.GetProperty("id").GetString() != "edit") throw new InvalidDataException("Missing module edit.");
            document.Replace("_window_", editor);
            replaced = true;
            var literalEdit = Visit();
            // With no image left, a refused close must preserve both the text
            // callbacks and the CxWindows session for the very next bind.
            if (NuiSolverInput.cxrs_nui_group_count(input.Context) > 0)
            {
                try
                {
                    NuiFlush.UnbindStandalone(input.Context);
                    throw new InvalidDataException("A live solver lost its text owner.");
                }
                catch (InvalidOperationException error) when (error.Message == "A native Kiwi solver still owns this queue.") { }
            }
            document.Update("name", JsonSerializer.SerializeToElement(message));
            var plainEdit = Visit();
            int extra = literalEdit.Indices - plainEdit.Indices;
            Console.WriteLine($"CX color page=cleared editIndices={extra} colored={literalEdit.Count}");
            if (literalEdit.Count != 0 || extra != 6 * (tagged.Length - message.Length))
                throw new InvalidDataException("CX hid literal editor characters.");

            // Use the module's text control with one tagged span over multiple lines.
            var text = JsonNode.Parse(root.GetProperty("children")[4].GetRawText())!;
            if (text["type"]!.GetValue<string>() != "text") throw new InvalidDataException("Missing module text.");
            text["width"] = 190;
            text["height"] = 135;
            text["value"] = tagged.Replace(message, string.Join(" ", Enumerable.Repeat(message, 4)));
            document.Replace("_window_", JsonSerializer.SerializeToElement(text));
            var block = Visit();
            Console.WriteLine($"CX color wrapped={block.Count} height={block.Height} font={font.Height}");
            if (block.Count < 4 * label.Count || block.Height <= font.Height)
                throw new InvalidDataException("CX lost the wrapped color span.");
            Console.WriteLine("CX color module=GodotNui6 codepage=live edit=literal label=colored disabled=raw wrap=carried");
        }
        finally
        {
            if (previous == null) WindowInputs.ReleaseLanguage();
            else WindowInputs.SetCodepage(previous);
            document.Update("caption", caption);
            document.Update("name", name);
            if (replaced)
            {
                document.Replace("_window_", root);
                document.Replace("replace", update.RootElement.GetProperty("layout"));
            }
        }
        if (Visit().Count != 0) throw new InvalidDataException("CX leaked a prior color span.");

        (int Count, float Height, int Indices) Visit()
        {
            body.Update();
            if (!draw()) throw new InvalidDataException("Missing module text frame.");
            (int Count, float Height, int Indices) result = (-1, 0, 0);
            _observe = () => result = Sample(*(int*)input.NullTexture);
            try { present(); }
            finally { _observe = null; }
            return result;
        }
    }

    [DllImport(NuklearContext.Library)] private static extern nint nwn_nui_font(nint ctx);

    internal static void Released(nint ctx)
    {
        if (NuiColorInput.cxrs_nui_color_detach(ctx) != 0)
            throw new InvalidDataException("CX accepted a stale text owner.");
        NuklearContext.CheckLocalInput((local, _) =>
        {
            var font = new NkUserFont(nwn_nui_font(local));
            var measure = new TextMeasure(font.UserData, font.Height, (NkFontTextWidthFn)font.Width);
            if (measure.Of("<cool>Hi</c>"u8) <= measure.Of("Hi"u8))
                throw new InvalidDataException("The font callback survived its queue.");
        });
        Console.WriteLine("CX color detached=clean");
    }
}
