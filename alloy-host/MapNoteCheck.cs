using System.Numerics;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Use the shipped note font and the actual window keyboard inputs without
    // starting a GPU or joining a module. The live trial also checks the draw.
    internal static string CheckMapFocus(string path)
    {
        using var inputs = JsonDocument.Parse(File.ReadAllBytes(path));
        var data = inputs.RootElement;
        if (!TextFonts.ParseTxi(data.GetProperty("font").GetString()!, data.GetProperty("txi").GetString()!, out var font))
            throw new InvalidDataException("Missing installed note font metrics.");
        LiveClient.RegisterObjectFactory(FrameRegistry.Global, new ExtenderLog());
        DbId scene = default, camera = default, edit = default;
        PanelEditor? editor = null;
        WindowInputs.Attach();
        try
        {
            WindowInputs.SetCodepage(data.GetProperty("single").Deserialize<int[]>()!);
            WindowInputs.SetEditKeys(data.GetProperty("keys").Deserialize<int[]>()!,
                data.GetProperty("ctrl").GetInt32(), data.GetProperty("shift").GetInt32());
            (scene, camera) = MapScene("map_pin_text");
            edit = TextObjects.Create(scene, -1);
            var doc = TextObjects.Of(edit) ?? throw new InvalidOperationException("No CX text object.");
            TextObjects.SetFont(doc, font);
            TextSlots.SetMaxWidth(edit, 2);
            TextSlots.SetMaxHeight(edit, 1);
            TextSlots.SetText(edit, "ab"u8);
            editor = new PanelEditor(edit);
            editor.Focus(true);

            // Begin a real selection, then deliver the same captured release as
            // map_note.gd. Late motion cannot continue that drag after restore.
            var start = new Vector3(0, -font.FontHeight / 2, 0);
            EditSelect.PointerStandalone(edit, start, false, false, false);
            EditSelect.PointerStandalone(edit, start + Vector3.UnitX, true, false, false);
            if (editor.Content(true) != "ab") throw new InvalidDataException("CX did not select the note by drag.");
            editor.Pointer(scene, camera, 0, 0, "up");
            EditSelect.PointerStandalone(edit, start, true, false, false);
            if (!editor.Focused || editor.Content(true) != "ab" || editor.Content(false) != "ab")
                throw new InvalidDataException("CX lost note focus or kept dragging after release.");

            var keys = WindowInputs.EditKeys;
            editor.Input("key", "", (int)keys.End, 0);
            editor.Input("key", "", (int)keys.Left, keys.ShiftMask);
            editor.Pointer(scene, camera, 0, 0, "up");
            if (editor.Content(true) != "b") throw new InvalidDataException("Release lost the keyboard selection.");
            editor.Input("insert", "c", 0, 0);
            if (editor.Content(false) != "ac" || editor.Content(true) != "")
                throw new InvalidDataException("CX could not replace the restored selection.");
        }
        finally
        {
            editor?.Close();
            if (SceneDb.Objects.Valid(edit)) TextObjects.Destroy(edit);
            if (SceneDb.Cameras.Valid(camera)) DestroySceneCamera(camera);
            if (SceneDb.Scenes.Valid(scene)) DestroyScene(scene);
            WindowInputs.Detach();
        }
        if (editor.Focused || SceneDb.Objects.Valid(edit) || SceneDb.Cameras.Valid(camera) || SceneDb.Scenes.Valid(scene))
            throw new InvalidOperationException("CX retained the retired note.");
        return $"CX map note {font.Name} PASS (drag release, late motion, keyboard selection, replacement, retirement)";
    }
}
