using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea PopupArea(int generation, int? view = null, int? serial = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale edit popup area.");
        if (view.HasValue) area.RequireEditPopup(view.Value, serial);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupOpen(int generation, int view, long owner, int slot, int serial)
    {
        try { PopupArea(generation).OpenEditPopup(view, owner, slot, serial); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = PopupArea(generation, view).EditPopupRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupLabel(int generation, int view, int slot, byte* label)
    {
        try { PopupArea(generation, view).SetEditPopupLabel(slot, Text(label)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupBounds(int generation, int view, int slot, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            PopupArea(generation, view).EditPopupBounds(slot).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupWindow(int generation, int view, int x, int y, int pressed, int hover, int focus)
    {
        try { PopupArea(generation, view).PlaceEditPopup(x, y, pressed, hover, InputBit(focus)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupPick(int generation, int view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = PopupArea(generation, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.PickEditPopup(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupInput(int generation, int view, int serial, byte* action, byte* text, int value, int mods,
        nint context, delegate* unmanaged<nint, byte*, void> clipboard)
    {
        try
        {
            if (clipboard == null || context == 0) throw new ArgumentNullException(nameof(clipboard));
            string? copy = PopupArea(generation, view, serial).EditPopupInput(Text(action), Text(text), value, mods);
            if (copy != null)
            {
                byte[] bytes = Encoding.UTF8.GetBytes(copy + "\0");
                fixed (byte* data = bytes) clipboard(context, data);
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupPointer(int generation, int view, int serial, int x, int y, byte* mode)
    {
        try
        {
            var area = PopupArea(generation, view, serial);
            string action = Text(mode);
            if (action != "up" && !(area.CameraPresented && _window?.Aligned == true))
                throw new InvalidOperationException("Edit popup has no presented window.");
            area.PointEditPopup(x, y, action);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupText(int generation, int view, int serial, int selected, byte* output, int capacity, int* length)
    {
        try
        {
            if (length == null) throw new ArgumentNullException(nameof(length));
            string result = PopupArea(generation, view, serial).EditPopupContent(InputBit(selected));
            *length = checked(Encoding.UTF8.GetByteCount(result) + 1);
            if (output != null)
            {
                if (capacity < *length) throw new InvalidOperationException("Popup changed during read.");
                Write(output, capacity, result);
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int EditPopupClose(int generation, int view)
    {
        try { PopupArea(generation, view).ReleaseEditPopup(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private static readonly string[] EditPopupTags = ["OkButton", "CancelButton", "MessageLabel", "EditBox"];
    private readonly DbId[] _popupBodies = new DbId[4], _popupText = new DbId[4];
    private readonly int[] _popupRefs = new int[2];
    private DbId _popupScene, _popupCamera, _popupPanel;
    private Vector4 _popupExtent;
    private long _popupOwner = -1;
    private int _popupSlot, _popupSerial, _popupView = -1, _popupPresents;
    private int? _popupIssued;
    private bool _popupPlaced;
    private PanelEditor? _popupEditor;
    private PanelEditor PopupEditor => _popupPlaced && _popupEditor != null ? _popupEditor :
        throw new InvalidOperationException("Popup editor not active.");

    internal void RequireEditPopup(int view, int? serial = null)
    {
        if (view != _popupView || serial.HasValue && serial.Value != _popupSerial || !HasPlayerPanel(_popupOwner) ||
            !SceneDb.Scenes.Valid(_popupScene) || !SceneDb.Cameras.Valid(_popupCamera) ||
            SceneDb.CamScene[_popupCamera.Index] != _popupScene || !SceneDb.Objects.Valid(_popupPanel) ||
            SceneDb.ObjScene[_popupPanel.Index] != _popupScene)
            throw new InvalidOperationException("Stale edit popup.");
        for (int i = 0; i < EditPopupTags.Length; i++)
        {
            if (i != 2) Child(_popupBodies[i], _popupPanel);
            Child(_popupText[i], i == 2 ? _popupPanel : _popupBodies[i]);
        }

        void Child(DbId obj, DbId parent)
        {
            if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != _popupScene ||
                SceneDb.ObjAttachTo[obj.Index] != parent)
                throw new InvalidOperationException("Detached edit popup control.");
        }
    }

    internal void OpenEditPopup(int view, long owner, int slot, int serial)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view <= _popupView || (uint)slot >= 36 || serial < 0 || !HasPlayerPanel(owner) || !GuiPass.Capturing)
            throw new InvalidOperationException("Invalid edit popup admission.");
        ReleaseEditPopup();
        _popupView = view;
        _popupOwner = owner;
        _popupSlot = slot;
        _popupSerial = serial;
        try
        {
            var root = JournalGui("util_editpopup");
            string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
            if (root.Get("Obj_Type")?.Integer != 3) throw new InvalidDataException("Invalid UTIL_EDITPOPUP root.");
            var controls = JournalChildren(root);
            (_popupScene, _popupCamera) = MapScene(model.ToUpperInvariant());
            _popupPanel = PartyControl(model, _popupScene);
            for (int i = 0; i < EditPopupTags.Length; i++)
            {
                if (!controls.TryGetValue(EditPopupTags[i], out var source) ||
                    !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                    source.Get("Obj_Type")?.Integer != (i switch { 2 => 5, 3 => 8, _ => 9 }) ||
                    source.Get("Obj_Caption")?.Struct is not { } caption ||
                    caption.Get("Obj_StrRef")?.Integer is not long reference)
                    throw new InvalidDataException($"Invalid edit popup control {EditPopupTags[i]}.");
                DbId control = _popupPanel;
                if (i != 2)
                {
                    control = _popupBodies[i] = PartyControl(JournalName(source, "Obj_ResRef"), _popupScene);
                    int part = JournalAnchor(_popupPanel, JournalName(source, "Obj_Parent_Hook"));
                    ObjectSlots.AttachAt(control, Facade.ObjectShell(control), _popupPanel, part, SceneDb.AttachTranslate);
                    PvpOffset(control, source, "Obj_");
                    if (i < 2)
                    {
                        if (reference < 0 || reference > int.MaxValue) throw new InvalidDataException("Invalid edit button reference.");
                        _popupRefs[i] = (int)reference;
                        SetScrollClip(control, "up");
                    }
                }
                // The command is one logical line. CX can wrap it inside the
                // original one-row view and scroll the caret to the active row.
                // Its non-wrapping InsertTextAtCaret discards overflow bytes.
                var text = _popupText[i] = TextObjects.Create(_popupScene, i < 2 ? 1 : -1);
                ConfigureDialogText(text, source, caption, control, i == 2, i >= 2);
            }
            HitFeed.Fold();
            Vector4 box = SheetBox(SceneDb.HitObjBMin[_popupPanel.Index], SceneDb.HitObjBMax[_popupPanel.Index]);
            _popupExtent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
            if (_popupExtent.Z <= 0 || _popupExtent.W <= 0) throw new InvalidDataException("Empty edit popup.");
            RequireEditPopup(view);
        }
        catch { ReleaseEditPopup(); throw; }
    }

    internal int EditPopupRef(int slot) => slot is 0 or 1 ? _popupRefs[slot] : throw new ArgumentOutOfRangeException(nameof(slot));

    internal void SetEditPopupLabel(int slot, string value)
    {
        if ((uint)slot >= _popupText.Length || slot != 3 && string.IsNullOrEmpty(value) ||
            slot == 3 && (_popupEditor != null || value.AsSpan().ContainsAny('\n', '\r')))
            throw new InvalidDataException("Invalid edit popup label or initial content.");
        var id = _popupText[slot];
        var doc = TextObjects.Of(id)!;
        byte[] bytes = PanelTextBytes(value);
        TextSlots.SetText(id, bytes);
        if (!EditSelect.Joined(doc).SequenceEqual(bytes) || PanelTextString(bytes) != value)
            throw new InvalidDataException($"Incomplete edit popup content for {EditPopupTags[slot]}.");
        TextSlots.RefreshDisplay(id);
        TextObjects.ShowAsManyLines(doc);
        DbAnim.ComposeFor(id);
        if (slot == 3) _popupEditor = new PanelEditor(id);
    }

    internal Vector4 EditPopupBounds(int slot)
    {
        if (slot == 4) return new(0, 0, _popupExtent.Z, _popupExtent.W);
        if ((uint)slot >= _popupText.Length) throw new ArgumentOutOfRangeException(nameof(slot));
        HitFeed.Sync();
        int p = (slot == 2 ? _popupText[slot] : _popupBodies[slot]).Index;
        var rect = SheetBox(SceneDb.HitObjBMin[p], SceneDb.HitObjBMax[p]);
        rect.X -= _popupExtent.X;
        rect.Y -= _popupExtent.Y;
        return rect;
    }

    internal void PlaceEditPopup(int x, int y, int pressed, int hover, bool focus)
    {
        if (pressed is < -1 or > 1 || hover is < -1 or > 1 || _popupEditor == null)
            throw new InvalidDataException("Invalid edit popup input.");
        if (!_popupPlaced || x != SceneDb.CamViewX[_popupCamera.Index] || y != SceneDb.CamViewY[_popupCamera.Index])
        {
            const float unit = TextObjects.UnitPerPixel;
            DbCamera.SetViewPort(_popupCamera, x, y, (int)_popupExtent.Z, (int)_popupExtent.W);
            DbCamera.SetPosition(_popupCamera, new(_popupExtent.X * unit, -(_popupExtent.Y + _popupExtent.W) * unit, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_popupCamera.Index]);
            _popupPresents = 0;
            _popupIssued = null;
        }
        for (int i = 0; i < 2; i++)
            SetScrollClip(_popupBodies[i], pressed == i ? "down" : hover == i ? "hilite" : "up");
        _popupEditor.Focus(focus);
        if (!_popupPlaced) HitFeed.Fold();
        _popupPlaced = true;
    }

    internal int PickEditPopup(int x, int y)
    {
        if (!_popupPlaced || _popupPresents == 0) return -1;
        DbId hit = CastPanel(_popupScene, _popupCamera, x, y, out _);
        if (hit.IsNull) return -1;
        if (hit == _popupPanel) return 4;
        int slot = Array.IndexOf(_popupText, hit);
        return slot >= 0 ? slot : Array.IndexOf(_popupBodies, hit);
    }

    internal string? EditPopupInput(string action, string text, int value, int mods)
    {
        if (action is not ("key" or "insert") || text.AsSpan().ContainsAny('\r','\n'))
            throw new InvalidDataException("Invalid command edit.");
        return PopupEditor.Input(action, text, value, mods);
    }

    internal string EditPopupContent(bool selected) => PopupEditor.Content(selected);
    internal void PointEditPopup(int x, int y, string action) => PopupEditor.Pointer(_popupScene, _popupCamera, x, y, action);

    private void RequestEditPopupView()
    {
        if (!_popupPlaced) return;
        RequireEditPopup(_popupView);
        RequestGuiView(_popupScene, _popupCamera);
    }

    internal object? EditPopupStats
    {
        get
        {
            if (!_popupPlaced) return null;
            var doc = TextObjects.Of(_popupText[3])!;
            int Recipe(DbId id) => _popupPresents > 0 ? ResidentPanelRecipe(id) : -1;
            return new
            {
                owner = _popupOwner, slot = _popupSlot, serial = _popupSerial, view = _popupView,
                scene = _popupScene.Value, camera = _popupCamera.Value, panel = _popupPanel.Value,
                model = SceneDb.ObjModel[_popupPanel.Index]?.Name, recipe = Recipe(_popupPanel),
                presents = _popupPresents, issued = _popupIssued, focused = PopupEditor.Focused,
                edit = _popupText[3].Value, box = _popupBodies[3].Value, boxModel = SceneDb.ObjModel[_popupBodies[3].Index]?.Name,
                caret = EditSelect.CaretAt(doc), anchor = doc.SelAnchor, lines = doc.LineCount, vertices = doc.QuadVerts,
                content = IsPrivateMenuTrial() ? PopupEditor.Content(false) : null,
                buttons = Enumerable.Range(0, 2).Select(slot =>
                {
                    DbId id = _popupBodies[slot];
                    return new { slot, button = id.Value, model = SceneDb.ObjModel[id.Index]?.Name, parent = SceneDb.ObjAttachTo[id.Index].Value,
                        clip = DbAnim.CurrentAnimation(id), recipe = Recipe(id) };
                }).ToArray(),
                labels = Enumerable.Range(0, 3).Select(slot =>
                {
                    DbId id = _popupText[slot];
                    var label = TextObjects.Of(id)!;
                    return new { slot, text = id.Value, caption = PanelTextString(EditSelect.Joined(label)), vertices = label.QuadVerts };
                }).ToArray()
            };
        }
    }

    internal void ReleaseEditPopup()
    {
        _popupPlaced = false;
        _popupEditor?.Close();
        _popupEditor = null;
        foreach (DbId text in _popupText)
            if (SceneDb.Objects.Valid(text)) TextObjects.Destroy(text);
        foreach (DbId control in _popupBodies)
            if (SceneDb.Objects.Valid(control)) DestroyModelObject(control);
        if (SceneDb.Objects.Valid(_popupPanel)) DestroyModelObject(_popupPanel);
        if (SceneDb.Cameras.Valid(_popupCamera)) DestroySceneCamera(_popupCamera);
        if (SceneDb.Scenes.Valid(_popupScene)) DestroyScene(_popupScene);
        Array.Clear(_popupText);
        Array.Clear(_popupBodies);
        Array.Clear(_popupRefs);
        _popupScene = _popupCamera = _popupPanel = default;
        _popupPresents = 0;
        _popupIssued = null;
        _popupSerial = _popupSlot = -1;
        _popupOwner = -1;
    }
}
