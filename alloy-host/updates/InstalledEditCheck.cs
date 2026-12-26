using System.Numerics;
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
        InstalledFieldCheck.Run(data, font.Name);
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
                WindowInputs.SetEditKeys(keys, ctrl, shift);
                CheckWindowEditor(scene, camera, edit, doc, font, expected);
            }
            finally { WindowInputs.ReleaseEditInputs(); }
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

    private static void CheckWindowEditor(DbId scene, DbId camera, DbId edit, TextDoc doc, TextFont font, string symbol)
    {
        var key = WindowInputs.EditKeys;
        var editor = new PanelEditor(edit);
        var setting = CX.Ui.UiKnobs.TextEdit;
        bool previous = setting.V;
        DbId second = default;
        PanelEditor? other = null;
        try
        {
            setting.SetTransient(true);
            editor.Focus(true);
            var start = new Vector3(0, -font.FontHeight / 2, 0);
            EditSelect.PointerStandalone(edit, start, false, false, false);
            EditSelect.PointerStandalone(edit, start + Vector3.UnitX, true, false, false);
            editor.Pointer(scene, camera, 0, 0, "up");
            EditSelect.PointerStandalone(edit, start, true, false, false);
            if (editor.Content(true) != "ab" || !TextQuads.Build(doc) || doc.SelRun < 0 || doc.CaretRun < 0)
                throw new InvalidDataException($"Missing CX drag range or quads {doc.SelRun}/{doc.CaretRun}.");
            editor.Input("key", "", (int)key.End, 0);
            editor.Input("key", "", (int)key.Left, key.ShiftMask);
            if (editor.Input("key", "", (int)key.C, key.CtrlMask) != "b" || editor.Content(true) != "b")
                throw new InvalidDataException("CX did not copy the reversed keyboard selection.");
            try { editor.Input("insert", "\0", 0, 0); throw new InvalidOperationException("NUL accepted."); }
            catch (InvalidDataException) { }
            if (editor.Content(true) != "b") throw new InvalidDataException("Invalid paste consumed a selection.");
            editor.Input("insert", symbol, 0, 0);
            if (editor.Content(false) != "a" + symbol || editor.Content(true) != "")
                throw new InvalidDataException("CX failed replacement.");
            editor.Input("key", "", (int)key.A, key.CtrlMask);
            if (editor.Input("key", "", (int)key.X, key.CtrlMask) != "a" + symbol || editor.Content(false) != "")
                throw new InvalidDataException("CX did not cut and return the active language bytes.");
            editor.Input("insert", "abc def", 0, 0);
            editor.Input("key", "", (int)key.Left, key.CtrlMask | key.ShiftMask);
            if (editor.Content(true) != "def") throw new InvalidDataException("Missing CX word selection.");
            EditSelect.PointerStandalone(edit, start, false, true, false);
            if (editor.Content(true) != "abc") throw new InvalidDataException("Missing double-click word.");
            EditSelect.PointerStandalone(edit, start, false, false, false);

            second = TextObjects.Create(scene, -1);
            var next = TextObjects.Of(second) ?? throw new InvalidOperationException("No second editor.");
            TextObjects.SetFont(next, font);
            TextSlots.SetMaxWidth(second, 2);
            TextSlots.SetMaxHeight(second, 1);
            TextSlots.SetText(second, "xy"u8);
            other = new PanelEditor(second);
            other.Focus(true);
            if (editor.Focused || doc.CaretVisible || doc.SelAnchor >= 0 || !TextQuads.Build(doc) ||
                doc.SelRun >= 0 || doc.CaretRun >= 0)
                throw new InvalidDataException("Previous window retained its selection or caret.");
            EditSelect.PointerStandalone(second, start, false, false, false);
            editor.Pointer(scene, camera, 0, 0, "up");
            try { editor.Input("key", "", (int)key.Delete, 0); throw new InvalidDataException("Stale key accepted."); }
            catch (InvalidOperationException) { }
            try { EditSelect.BlurStandalone(edit); throw new InvalidDataException("Stale blur accepted."); }
            catch (InvalidOperationException) { }
            EditSelect.PointerStandalone(second, start + Vector3.UnitX, true, false, false);
            other.Pointer(scene, camera, 0, 0, "up");
            if (other.Content(true) != "xy") throw new InvalidDataException("Stale event disturbed current selection.");
            other.Close();
            TextObjects.Destroy(second);
            var retired = second;
            second = TextObjects.Create(scene, -1);
            if (second.IsNull || retired == second || TextObjects.Of(retired) != null)
                throw new InvalidDataException("CX admitted a retired document identity.");
            editor.Focus(true);
            try { EditSelect.PointerStandalone(retired, start, false, false, false); throw new InvalidDataException("Stale click accepted."); }
            catch (InvalidOperationException) { }
            setting.SetTransient(false);
            EditSelect.PointerStandalone(edit, start, false, true, false);
            editor.Input("key", "", (int)key.A, key.CtrlMask);
            if (editor.Content(true) != "" || EditSelect.CaretAt(doc) != 0 ||
                editor.Input("key", "", (int)key.X, key.CtrlMask) != null || editor.Content(false) != "abc def")
                throw new InvalidDataException("Disabled modern editing took an action or lost plain clicks.");
            editor.Close();
            setting.SetTransient(true);
            if (EditSelect.OnKey(key.A, key.CtrlMask)) throw new InvalidDataException("Editor still active after close.");
            Console.WriteLine("CX editor live drag=quads copy=reverse paste=checked cut=localized word=rust transfer=clean stale=refused disabled=plain release=clean");
        }
        finally
        {
            other?.Close();
            editor.Close();
            if (SceneDb.Objects.Valid(second)) TextObjects.Destroy(second);
            setting.SetTransient(previous);
        }
    }
}
