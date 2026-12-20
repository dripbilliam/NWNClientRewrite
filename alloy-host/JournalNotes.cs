using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalNoteOpen(int generation, int view, byte* text)
    {
        try { JournalArea(generation, view).OpenJournalNote(Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalNoteFocus(int generation, int view, int focus, byte* notice)
    {
        try
        {
            if (focus is not (0 or 1)) throw new ArgumentException("Invalid journal focus.");
            JournalArea(generation, view).FocusJournalNote(focus != 0, Text(notice));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalNoteInput(int generation, int view, int page, byte* action, byte* text, int value, int mods,
        nint context, delegate* unmanaged<nint, byte*, void> clipboard)
    {
        try
        {
            if (clipboard == null || context == 0) throw new ArgumentNullException(nameof(clipboard));
            if (JournalArea(generation, view).EditJournalNote(page, Text(action), Text(text), value, mods) is string copy)
            {
                byte[] utf8 = Encoding.UTF8.GetBytes(copy + "\0");
                fixed (byte* data = utf8) clipboard(context, data);
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalNotePointer(int generation, int view, int page, int x, int y, byte* mode)
    {
        try
        {
            var area = JournalArea(generation, view);
            string action = Text(mode);
            if (action != "up" && !(area.CameraPresented && _window?.Aligned == true))
                throw new InvalidOperationException("Journal pointer has no presented window.");
            area.PointJournalNote(page, x, y, action);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalNoteText(int generation, int view, int page, int selected, byte* outcome, int capacity, int* length)
    {
        try
        {
            if (length == null) throw new ArgumentNullException(nameof(length));
            if (selected is not (0 or 1)) throw new ArgumentException("Invalid journal selection.");
            string result = JournalArea(generation, view).JournalNoteContent(page, selected != 0);
            *length = checked(Encoding.UTF8.GetByteCount(result) + 1);
            if (outcome != null)
            {
                if (capacity < *length) throw new InvalidOperationException("Journal notes grew during read.");
                Write(outcome, capacity, result);
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalNoteMetrics(int generation, int view, int page, float* outcome)
    {
        try
        {
            if (outcome == null) throw new ArgumentNullException(nameof(outcome));
            JournalArea(generation, view).JournalNoteMetrics(page).CopyTo(new Span<float>(outcome, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _journalNoteBox, _journalNoteText, _journalNoteNotice;
    private PanelEditor? _journalNoteEditor;

    private float OpenJournalNotePage(Vector3 pages)
    {
        var root = JournalGui("jnl_page_notes");
        if (root.Get("Obj_Type")?.Integer != 3 || !JournalName(root, "Obj_ResRef").Equals("gui_empty", StringComparison.OrdinalIgnoreCase) ||
            !JournalChildren(root).TryGetValue("TextBox", out var box) || box.Get("Obj_Type")?.Integer != 8 ||
            !JournalName(box, "Obj_Parent").Equals(JournalName(root, "Obj_Tag"), StringComparison.OrdinalIgnoreCase) ||
            !JournalName(box, "Obj_Parent_Hook").Equals(JournalName(root, "Obj_ResRef"), StringComparison.OrdinalIgnoreCase) ||
            box.Get("Obj_Caption")?.Struct is not { } caption)
            throw new InvalidDataException("Invalid journal notes control.");
        string model = JournalName(box, "Obj_ResRef");
        if (!model.Equals("edit_jnl_348x408", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Invalid journal notes model.");

        // The GUI page is empty. Its sole editor is positioned relative to the
        // panel's pages dummy, with coordinates from the installed TextBox.
        var offset = new Vector3(JournalNumber(box, "Obj_X"), JournalNumber(box, "Obj_Y"), JournalNumber(box, "Obj_Z"));
        var edit = _journalNoteBox = PartyControl(model, _journalScene);
        ObjectSlots.AttachAt(edit, Facade.ObjectShell(edit), _journalPanel, JournalAnchor(_journalPanel, "pages"), SceneDb.AttachTranslate);
        if (TextSlots.SetPositionOffset(edit, offset) == 0)
            throw new InvalidOperationException("CX refused the journal editor position.");
        DbAnim.ComposeFor(edit);
        foreach (string hook in new[] { "text0", "text1", "scrollmin", "scrollmax" })
            JournalAnchor(edit, hook);

        var text = _journalNoteText = TextObjects.Create(_journalScene, -1);
        if (text.IsNull || TextSlots.SetFont(text, JournalName(caption, "AurString_Font")) < 0 ||
            TextSlots.AttachCornersToObjects(text, edit, "text0", "text1") == 0 ||
            TextObjects.Of(text) is not { MaxWidth: > 0, MaxHeight: > 0 })
            throw new InvalidDataException("Missing CX journal editor font or text rectangle.");
        TextSlots.SetTextWrapping(text, true);
        TextSlots.SetAlignment(text, JournalNumber(caption, "AurString_AlignH"));
        TextSlots.SetAlignmentVertical(text, JournalNumber(caption, "AurString_AlignV"));
        TextSlots.SetColorDefault(text, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
            JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
        DbAnim.ComposeFor(text);
        return pages.Y + offset.Y;
    }

    private void RequireJournalNotePage()
    {
        if (_journalPage != 2 || !SceneDb.Objects.Valid(_journalNoteBox) || !SceneDb.Objects.Valid(_journalNoteText) ||
            SceneDb.ObjScene[_journalNoteBox.Index] != _journalScene || SceneDb.ObjScene[_journalNoteText.Index] != _journalScene ||
            SceneDb.ObjAttachTo[_journalNoteBox.Index] != _journalPanel ||
            SceneDb.ObjAttachPart[_journalNoteBox.Index] != JournalAnchor(_journalPanel, "pages") ||
            SceneDb.ObjAttachTo[_journalNoteText.Index] != _journalNoteBox ||
            SceneDb.ObjAttachPart[_journalNoteText.Index] != JournalAnchor(_journalNoteBox, "text0") ||
            TextObjects.Of(_journalNoteText) == null)
            throw new InvalidOperationException("Stale journal notes page.");
    }

    internal void OpenJournalNote(string text)
    {
        RequireJournalNotePage();
        if (_journalPlaced || _journalNoteEditor != null)
            throw new InvalidOperationException("Repeated journal notes admission.");
        byte[] bytes = PanelTextBytes(text);
        TextSlots.SetText(_journalNoteText, bytes);
        var doc = TextObjects.Of(_journalNoteText)!;
        if (!EditSelect.Joined(doc).SequenceEqual(bytes) || PanelTextString(bytes) != text)
            throw new InvalidDataException("CX could not retain the journal notes.");
        TextSlots.RefreshDisplay(_journalNoteText);
        DbAnim.ComposeFor(_journalNoteText);
        HitFeed.Fold();
        _journalNoteEditor = new PanelEditor(_journalNoteText);
    }

    private PanelEditor JournalEditor(int page)
    {
        if (page != 2 || !_journalPlaced || _journalNoteEditor == null)
            throw new InvalidOperationException("No active journal editor.");
        RequireJournalNotePage();
        return _journalNoteEditor;
    }

    internal void FocusJournalNote(bool focus, string notice)
    {
        JournalEditor(2).Focus(focus);
        if (notice.Length == 0)
        {
            if (!_journalNoteNotice.IsNull) TextObjects.Destroy(_journalNoteNotice);
            _journalNoteNotice = default;
            return;
        }

        // Leave the rest of the Messages strip to the profile storage error.
        if (_journalNoteNotice.IsNull)
        {
            Vector4 button = JournalPageBounds(7);
            float start = button.X + button.Z + 4;
            var text = _journalNoteNotice = TextObjects.Create(_journalScene, -1);
            if (text.IsNull || start >= _journalExtent.Z || TextSlots.SetFont(text, "fnt_galahad14") < 0)
                throw new InvalidDataException("Missing journal notice caption.");
            const float unit = TextObjects.UnitPerPixel;
            TextSlots.SetPosition(text, new((_journalExtent.X + start) * unit, -(_journalExtent.Y + button.Y) * unit, .1f));
            TextSlots.SetMaxWidth(text, (_journalExtent.Z - start) * unit);
            TextSlots.SetMaxHeight(text, button.W * unit);
            TextSlots.SetTextWrapping(text, true);
            TextSlots.SetColorDefault(text, 1, .6f, .5f, 1);
        }
        var warning = TextObjects.Of(_journalNoteNotice)!;
        byte[] bytes = PanelTextBytes(notice);
        if (EditSelect.Joined(warning).SequenceEqual(bytes)) return;
        TextSlots.SetText(_journalNoteNotice, bytes);
        if (!EditSelect.Joined(warning).SequenceEqual(bytes))
            throw new InvalidDataException("CX could not retain the journal storage notice.");
        TextSlots.RefreshDisplay(_journalNoteNotice);
        DbAnim.ComposeFor(_journalNoteNotice);
    }

    internal string? EditJournalNote(int page, string action, string text, int value, int mods) =>
        JournalEditor(page).Input(action, text, value, mods);

    internal string JournalNoteContent(int page, bool selected) => JournalEditor(page).Content(selected);

    internal void PointJournalNote(int page, int x, int y, string mode)
    {
        if (mode != "up" && _journalPresents == 0)
            throw new InvalidOperationException("No presented journal editor.");
        JournalEditor(page).Pointer(_journalScene, _journalCamera, x, y, mode);
    }

    internal Vector4 JournalNoteMetrics(int page)
    {
        var metrics = JournalEditor(page).Metrics();
        metrics.W = TextObjects.Of(_journalNoteText)!.MaxHeight / TextObjects.UnitPerPixel;
        return metrics;
    }

    private int PickJournalNote(DbId hit)
    {
        RequireJournalNotePage();
        return hit == _journalNoteBox || hit == _journalNoteText ? 16 : -1;
    }

    private Vector4 JournalNoteBounds()
    {
        RequireJournalNotePage();
        var doc = TextObjects.Of(_journalNoteText)!;
        Vector3 pos = SceneDb.ObjPos[_journalNoteText.Index];
        var rect = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        rect.X -= _journalExtent.X;
        rect.Y -= _journalExtent.Y;
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException("Empty journal notes rectangle.");
        return rect;
    }

    private object? JournalNoteStats
    {
        get
        {
            if (_journalNoteEditor == null || !_journalPlaced) return null;
            Vector4 metrics = JournalNoteMetrics(2);
            var doc = TextObjects.Of(_journalNoteText)!;
            return new
            {
                model = SceneDb.ObjModel[_journalNoteBox.Index]?.Name, parent = SceneDb.ObjAttachTo[_journalNoteBox.Index].Value,
                editor = _journalNoteBox.Value, text = _journalNoteText.Value, recipe = JournalRecipe(_journalNoteBox),
                vertices = doc.QuadVerts, caret = EditSelect.CaretAt(doc), anchor = doc.SelAnchor,
                focus = _journalNoteEditor.Focused, top = metrics.Y, total = metrics.X, viewport = metrics.W,
                step = metrics.Z, lines = doc.LineCount, length = EditSelect.Total(doc),
                notice = _journalNoteNotice.Value, noticeVertices = TextObjects.Of(_journalNoteNotice)?.QuadVerts ?? 0
            };
        }
    }

    private void ReleaseJournalNote()
    {
        _journalNoteEditor?.Close();
        _journalNoteEditor = null;
        if (SceneDb.Objects.Valid(_journalNoteNotice)) TextObjects.Destroy(_journalNoteNotice);
        if (SceneDb.Objects.Valid(_journalNoteText)) TextObjects.Destroy(_journalNoteText);
        if (SceneDb.Objects.Valid(_journalNoteBox)) DestroyModelObject(_journalNoteBox);
        _journalNoteBox = _journalNoteText = _journalNoteNotice = default;
    }
}
