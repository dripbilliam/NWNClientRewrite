using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static void CheckInstalledEditor()
    {
        string path = Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS") ??
            throw new InvalidOperationException("Missing installed editor inputs.");
        using var inputs = JsonDocument.Parse(File.ReadAllBytes(path));
        var data = inputs.RootElement;
        int[] single = data.GetProperty("single").Deserialize<int[]>()!;
        int[] keys = data.GetProperty("keys").Deserialize<int[]>()!;
        int ctrl = data.GetProperty("ctrl").GetInt32();
        int shift = data.GetProperty("shift").GetInt32();
        if (single.Length != 256 || keys.Length != 19 || ctrl == 0 || shift == 0 ||
            !TextFonts.ParseTxi(data.GetProperty("font").GetString()!, data.GetProperty("txi").GetString()!, out var font))
            throw new InvalidDataException("Invalid installed editor inputs.");
        var (scene, camera) = MapScene("map_pin_text");
        DbId edit = default;
        try
        {
            edit = TextObjects.Create(scene, -1);
            var doc = TextObjects.Of(edit) ?? throw new InvalidOperationException("Missing text document.");
            TextObjects.SetFont(doc, font);
            TextSlots.SetMaxWidth(edit, 2);
            TextSlots.SetMaxHeight(edit, 1);
            TextSlots.SetText(edit, "ab"u8);
            TextSlots.SetCaretVisible(edit, true);
            int prior = doc.SelAnchor;
            bool took = EditSelect.OnKey((uint)keys[5], ctrl);
            int unmapped = Enumerable.Range(0, 256).First(i => single[i] > 255 && Native.Codepoint((byte)i) != single[i]);
            Console.WriteLine($"CX editor control {font.Name} visible={doc.CaretVisible} select={took} anchor={doc.SelAnchor} byte={unmapped} original={Native.Codepoint((byte)unmapped)} installed={single[unmapped]}");
            if (!doc.CaretVisible || took || doc.SelAnchor != prior || EditSelect.Total(doc) != 2)
                throw new InvalidDataException("Recheck original document access.");
            int original = Native.Codepoint((byte)unmapped);
            try
            {
                WindowInputs.SetCodepage(single);
                WindowInputs.SetCodepage(single);
                if (Enumerable.Range(0, 256).Any(i => Native.Codepoint((byte)i) != single[i]))
                    throw new InvalidDataException("CX did not receive the complete code page.");
                string expected = char.ConvertFromUtf32(single[unmapped]);
                string display = Native.EngineText(((char)unmapped).ToString());
                if (display != expected || PanelTextString([(byte)unmapped]) != expected ||
                    !PanelTextBytes(expected).AsSpan().SequenceEqual([(byte)unmapped]))
                    throw new InvalidDataException("Unexpected language mapping in the editor.");
                int[] bad = (int[])single.Clone();
                bad[unmapped] = 0x110000;
                try { WindowInputs.SetCodepage(bad); throw new InvalidOperationException("Invalid language table accepted."); }
                catch (InvalidDataException) { }
                if (Native.Codepoint((byte)unmapped) != single[unmapped])
                    throw new InvalidDataException("Invalid input replaced the active language table.");
            }
            finally { WindowInputs.ReleaseLanguage(); }
            if (Native.Codepoint((byte)unmapped) != original || WindowInputs.HasGameByte((char)single[unmapped]))
                throw new InvalidDataException("Language table survived release.");
            Console.WriteLine("CX editor language entries=256 display=verified invalid=refused released=True");
        }
        finally
        {
            if (SceneDb.Objects.Valid(edit)) TextObjects.Destroy(edit);
            DestroySceneCamera(camera);
            DestroyScene(scene);
        }
    }
}