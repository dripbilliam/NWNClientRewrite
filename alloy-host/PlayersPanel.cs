using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea PvpArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale player-list area.");
        if (view.HasValue) area.RequirePvp(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpOpen(int generation, int view, long owner)
    {
        try { PvpArea(generation).OpenPvp(view, owner); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = PvpArea(generation, view).PvpLabelRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpLabel(int generation, int view, int slot, byte* text)
    {
        try { PvpArea(generation, view).SetPvpLabel(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpAction(int generation, int view, int slot, byte* icon, int enabled)
    {
        try
        {
            if (enabled is not (0 or 1)) throw new InvalidDataException("Invalid player action state.");
            PvpArea(generation, view).SetPvpAction(slot, Text(icon), enabled != 0);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpWindow(int generation, int view, int x, int y, int pressed, int hover)
    {
        try { PvpArea(generation, view).PlacePvp(x, y, pressed, hover); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpPick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var area = PvpArea(generation, view);
            *hit = area.CameraPresented && _window?.Aligned == true ? area.PickPvp(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            PvpArea(generation, view).PvpBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PvpClose(int generation, int view)
    {
        try { PvpArea(generation, view).ReleasePvp(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The server does not disclose the Boot/Ban privilege. Neither control
    // owns an object, a hit target or an action in this window.
    private static readonly string[] PvpTags = ["XButton", "TGuiLabel3", "inviteButton", "LeaveButton",
        "TransferButton", "TellButton", "PvPSettingLabel", "TGuiLabel", "TGuiLabel1", "TGuiLabel2"];
    private static readonly int[] PvpButtons = [0, 2, 3, 4, 5], PvpLabels = [1, 6, 7, 8, 9, 10];
    private const int PvpHelpGap = 4, PvpHelpHeight = 24;
    private readonly DbId[] _pvpControls = new DbId[11];
    private readonly int[] _pvpRefs = new int[11];
    private DbId _pvpScene, _pvpCamera, _pvpPanel, _pvpList;
    private Vector4 _pvpExtent;
    private int _pvpView = -1, _pvpPresents, _pvpInputs, _pvpEnabled;
    private long _pvpOwner = -1;
    private bool _pvpPlaced;
    private int? _pvpIssued;

    internal void RequirePvp(int view)
    {
        if (view != _pvpView || !HasPlayerPanel(_pvpOwner) ||
            !SceneDb.Scenes.Valid(_pvpScene) || !SceneDb.Cameras.Valid(_pvpCamera) ||
            SceneDb.CamScene[_pvpCamera.Index] != _pvpScene || !SceneDb.Objects.Valid(_pvpPanel) ||
            SceneDb.ObjScene[_pvpPanel.Index] != _pvpScene || !Attached(_pvpList) ||
            SceneDb.ObjAttachPart[_pvpList.Index] != JournalAnchor(_pvpPanel, "playerlist"))
            throw new InvalidOperationException("Stale player-list view.");
        foreach (DbId id in _pvpControls)
            if (!Attached(id)) throw new InvalidOperationException("Detached player-list control.");

        bool Attached(DbId id) => SceneDb.Objects.Valid(id) && SceneDb.ObjScene[id.Index] == _pvpScene &&
            SceneDb.ObjAttachTo[id.Index] == _pvpPanel;
    }

    private void CreatePvpPanel()
    {
        GffStruct root = JournalGui("ingame_pvp");
        string tag = JournalName(root, "Obj_Tag"), model = JournalName(root, "Obj_ResRef");
        if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_ig_pvp", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Invalid player-list panel.");
        var controls = JournalChildren(root);
        (_pvpScene, _pvpCamera) = MapScene(model);
        _pvpPanel = PartyControl(model, _pvpScene);

        for (int slot = 0; slot < PvpTags.Length; slot++)
        {
            if (!controls.TryGetValue(PvpTags[slot], out var source) ||
                !tag.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Missing player-list control {PvpTags[slot]}.");
            int anchor = JournalAnchor(_pvpPanel, JournalName(source, "Obj_Parent_Hook"));
            if (slot is 0 or >= 2 and <= 5)
            {
                string name = JournalName(source, "Obj_ResRef");
                if (source.Get("Obj_Type")?.Integer != 1 ||
                    !name.Equals(slot == 0 ? "ctl_btn_x" : "ctl_ig_btn_icon", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid player-list button {slot}.");
                DbId button = _pvpControls[slot] = PartyControl(name, _pvpScene);
                ObjectSlots.AttachAt(button, Facade.ObjectShell(button), _pvpPanel, anchor, SceneDb.AttachTranslate);
                PvpOffset(button, source, "Obj_");
                SetScrollClip(button, slot == 0 ? "up" : "disabled");
            }
            else
            {
                if (source.Get("Obj_Type")?.Integer != 5 || source.Get("Obj_Caption")?.Struct is not { } caption ||
                    caption.Get("Obj_StrRef")?.Integer is not long reference ||
                    (slot == 6 ? reference != uint.MaxValue : reference is < 0 or > int.MaxValue))
                    throw new InvalidDataException($"Invalid player-list caption {slot}.");
                _pvpRefs[slot] = slot == 6 ? -1 : (int)reference;
                var label = CreatePvpText(slot, anchor, JournalName(caption, "AurString_Font"),
                    JournalNumber(source, "Obj_Label_Width"), JournalNumber(source, "Obj_Label_Height"));
                PvpOffset(label, source, "Obj_Label_");
                TextSlots.SetAlignment(label, JournalNumber(caption, "AurString_AlignH"));
                TextSlots.SetAlignmentVertical(label, JournalNumber(caption, "AurString_AlignV"));
                TextSlots.SetColorDefault(label, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
                    JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
            }
        }

        // The list is a dummy model. Its hooks, not its nonexistent mesh,
        // locate the row viewport, first player and native scrollbar.
        _pvpList = PartyControl("ctl_ig_plyr_list", _pvpScene, _pvpPanel, "playerlist");
        HitFeed.Fold();
        var rect = SheetBox(SceneDb.HitObjBMin[_pvpPanel.Index], SceneDb.HitObjBMax[_pvpPanel.Index]);
        _pvpExtent = new(MathF.Round(rect.X), MathF.Round(rect.Y), MathF.Round(rect.Z),
            MathF.Round(rect.W) + PvpHelpGap + PvpHelpHeight);

        // The client feedback line is below the backing, outside the clipped
        // roster. Anchor it to the installed panel's helptext dummy.
        const float unit = TextObjects.UnitPerPixel;
        var help = CreatePvpText(10, JournalAnchor(_pvpPanel, "helptext"), "fnt_galahad14",
            _pvpExtent.Z * unit, PvpHelpHeight * unit);
        var position = new Vector3(_pvpExtent.X * unit, -(_pvpExtent.Y + _pvpExtent.W - PvpHelpHeight) * unit, .1f);
        if (TextSlots.SetPositionOffset(help, position - PanelHook(_pvpPanel, "helptext")) == 0)
            throw new InvalidOperationException("CX refused player-list feedback placement.");
        TextSlots.SetColorDefault(help, 1, 1, 1, 1);
        DbAnim.ComposeFor(help);
    }

    private DbId CreatePvpText(int slot, int anchor, string font, float width, float height)
    {
        DbId text = _pvpControls[slot] = TextObjects.Create(_pvpScene, 1);
        if (text.IsNull || width <= 0 || height <= 0 || TextSlots.SetFont(text, font) < 0)
            throw new InvalidDataException($"Missing player-list label {slot} or font {font}.");
        TextSlots.AttachToPart(text, _pvpPanel, anchor, 1);
        TextSlots.SetMaxWidth(text, width);
        TextSlots.SetMaxHeight(text, height);
        TextSlots.SetTextWrapping(text, false);
        return text;
    }

    private static void PvpOffset(DbId id, GffStruct source, string prefix)
    {
        if (TextSlots.SetPositionOffset(id, new(JournalNumber(source, prefix + "X"),
                JournalNumber(source, prefix + "Y"), JournalNumber(source, prefix + "Z"))) == 0)
            throw new InvalidOperationException("CX refused player-list control placement.");
        DbAnim.ComposeFor(id);
    }

    internal void OpenPvp(int view, long owner)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view < _pvpView || view == _pvpView && (_pvpScene.IsNull || owner != _pvpOwner))
            throw new InvalidOperationException("Stale player-list admission.");
        if (!HasPlayerPanel(owner) || !GuiPass.Capturing)
            throw new InvalidOperationException("Missing player-list owner or GUI.");
        if (_pvpOwner != owner) ReleasePvp();
        if (view == _pvpView) { RequirePvp(view); return; }
        try
        {
            if (_pvpScene.IsNull) CreatePvpPanel();
            else ReleasePvpRows();
            _pvpOwner = owner;
            _pvpView = view;
            _pvpPlaced = false;
            _pvpPresents = _pvpInputs = _pvpEnabled = 0;
            _pvpIssued = null;
            RequirePvp(view);
        }
        catch { ReleasePvp(); throw; }
    }

    internal int PvpLabelRef(int slot)
    {
        if (slot is not (1 or 7 or 8 or 9)) throw new ArgumentOutOfRangeException(nameof(slot));
        return _pvpRefs[slot];
    }

    internal void SetPvpLabel(int slot, string value)
    {
        if (slot is not (1 or >= 6 and <= 10) || slot is not (6 or 10) && string.IsNullOrWhiteSpace(value))
            throw new InvalidDataException($"Invalid player-list caption {slot}.");
        var label = _pvpControls[slot];
        byte[] payload = PanelTextBytes(value);
        var doc = TextObjects.Of(label)!;
        if ((_pvpInputs & (1 << slot)) == 0 || !EditSelect.Joined(doc).SequenceEqual(payload))
        {
            TextSlots.SetText(label, payload);
            if (!EditSelect.Joined(doc).SequenceEqual(payload))
                throw new InvalidDataException($"Incomplete player-list caption {slot}.");
            TextSlots.RefreshDisplay(label);
            DbAnim.ComposeFor(label);
        }
        _pvpInputs |= 1 << slot;
    }

    internal void SetPvpAction(int slot, string icon, bool enabled)
    {
        if (slot is < 2 or > 5 || string.IsNullOrWhiteSpace(icon) || icon.Length > 16)
            throw new InvalidDataException($"Invalid player action {slot}.");
        var button = _pvpControls[slot];
        int part = JournalAnchor(button, "plane55");
        if (ObjectTex.Replace(button, "gui_replace01", icon, kind: TexKind.Plain) != 1 ||
            !SheetImage(part).Equals(icon, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"CX refused player action {slot} image {icon}.");
        if (enabled) _pvpEnabled |= 1 << slot;
        else _pvpEnabled &= ~(1 << slot);
        _pvpInputs |= 1 << slot;
    }

    private bool PvpEnabled(int slot) => slot == 0 || (_pvpEnabled & (1 << slot)) != 0;

    internal void PlacePvp(int x, int y, int pressed, int hover)
    {
        if (_pvpInputs != (1 << _pvpControls.Length) - 2 ||
            pressed is not (-1 or 0 or >= 2 and <= 5) || hover is not (-1 or 0 or >= 2 and <= 5))
            throw new InvalidDataException("Incomplete player-list view or invalid action state.");
        if (!_pvpPlaced || x != SceneDb.CamViewX[_pvpCamera.Index] || y != SceneDb.CamViewY[_pvpCamera.Index])
        {
            DbCamera.SetViewPort(_pvpCamera, x, y, (int)_pvpExtent.Z, (int)_pvpExtent.W);
            DbCamera.SetPosition(_pvpCamera, new(_pvpExtent.X * TextObjects.UnitPerPixel,
                -(_pvpExtent.Y + _pvpExtent.W) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_pvpCamera.Index]);
            _pvpPresents = 0;
            _pvpIssued = null;
        }
        SetScrollClip(_pvpControls[0], pressed == 0 ? "down" : "up");
        for (int slot = 2; slot <= 5; slot++)
            SetScrollClip(_pvpControls[slot], !PvpEnabled(slot) ? "disabled" : pressed == slot ? "uncheckeddown" :
                hover == slot ? "hilite" : "uncheckedup");
        PlacePvpRows(x, y);
        if (!_pvpPlaced) HitFeed.Fold();
        _pvpPlaced = true;
    }

    internal Vector4 PvpBounds(int slot)
    {
        if (slot >= 16) return PvpRowBounds(slot);
        if (slot == 12) return new(0, 0, _pvpExtent.Z, _pvpExtent.W - PvpHelpGap - PvpHelpHeight);
        if (slot == 13) return new(0, 0, _pvpExtent.Z, _pvpExtent.W);
        if ((uint)slot >= _pvpControls.Length) throw new ArgumentOutOfRangeException(nameof(slot));
        var obj = _pvpControls[slot];
        Vector4 rect;
        if (TextObjects.Of(obj) is { } doc)
        {
            Vector3 pos = SceneDb.ObjPos[obj.Index];
            rect = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        }
        else
        {
            HitFeed.Sync();
            rect = SheetBox(SceneDb.HitObjBMin[obj.Index], SceneDb.HitObjBMax[obj.Index]);
        }
        rect.X -= _pvpExtent.X;
        rect.Y -= _pvpExtent.Y;
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Empty CX player-list bounds {slot}.");
        return rect;
    }

    internal int PickPvp(int x, int y)
    {
        if (!_pvpPlaced || _pvpPresents == 0) return -1;
        DbId hit = CastPanel(_pvpScene, _pvpCamera, x, y, out int part);
        int row = PickPvpRow(x, y, hit, part);
        if (row >= 0) return row;
        return hit.IsNull ? -1 : Array.IndexOf(_pvpControls, hit);
    }

    private void RequestPvpView()
    {
        if (!_pvpPlaced) return;
        RequirePvp(_pvpView);
        RequestGuiView(_pvpScene, _pvpCamera);
        RequestPvpRows();
    }

    private int PvpRecipe(DbId model, string? partName = null)
        => _pvpPlaced && _pvpPresents > 0 ? ResidentPanelRecipe(model, partName) : -1;

    private static int ResidentPanelRecipe(DbId model, string? partName = null)
        => ResidentPanelRecipe(model, out _, partName);

    private static int ResidentPanelRecipe(DbId model, out TexId texture, string? partName = null)
    {
        texture = default;
        if (!SceneDb.Objects.Valid(model)) return -1;
        int first = partName == null ? SceneDb.ObjPartFirst[model.Index] : JournalAnchor(model, partName);
        int count = partName == null ? SceneDb.ObjPartCount[model.Index] : 1;
        for (int p = first; p < first + count; p++)
        {
            int recipe = SceneDb.PartRecipe[p];
            if (recipe < 0 || !SceneDb.PartEnabled[p] || SceneDb.PartMerged[p]) continue;
            var tex = SceneDb.PartTex(p, recipe, 0);
            if (tex.IsNull || TexRegistry.StateOf(tex) != TexState.Resident) continue;
            texture = tex;
            return recipe;
        }
        return -1;
    }

    internal object? PvpStats => _pvpScene.IsNull ? null : new
    {
        owner = _pvpOwner, view = _pvpView, scene = _pvpScene.Value, camera = _pvpCamera.Value,
        x = SceneDb.CamViewX[_pvpCamera.Index], y = SceneDb.CamViewY[_pvpCamera.Index],
        panel = _pvpPanel.Value, list = _pvpList.Value, recipe = PvpRecipe(_pvpPanel),
        presents = _pvpPresents, issued = _pvpIssued,
        buttons = PvpButtons.Select(slot =>
        {
            var button = _pvpControls[slot];
            return new
            {
                slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button),
                icon = slot == 0 ? "" : SheetImage(JournalAnchor(button, "plane55")),
                enabled = PvpEnabled(slot), recipe = PvpRecipe(button, slot == 0 ? null : "plane55")
            };
        }).ToArray(),
        labels = PvpLabels.Select(slot =>
        {
            var text = _pvpControls[slot];
            var doc = TextObjects.Of(text)!;
            return new
            {
                slot, text = text.Value, parent = SceneDb.ObjAttachTo[text.Index].Value,
                labelRef = slot == 10 ? -1 : _pvpRefs[slot], caption = PanelTextString(EditSelect.Joined(doc)),
                vertices = doc.QuadVerts
            };
        }).ToArray(),
        rows = PvpRowsStats
    };

    internal void ReleasePvp()
    {
        _pvpPlaced = false;
        ReleasePvpRows();
        foreach (DbId id in _pvpControls)
        {
            if (!SceneDb.Objects.Valid(id)) continue;
            if (TextObjects.Of(id) != null) TextObjects.Destroy(id);
            else DestroyModelObject(id);
        }
        Array.Clear(_pvpControls);
        Array.Clear(_pvpRefs);
        if (SceneDb.Objects.Valid(_pvpList)) DestroyModelObject(_pvpList);
        if (SceneDb.Objects.Valid(_pvpPanel)) DestroyModelObject(_pvpPanel);
        if (SceneDb.Cameras.Valid(_pvpCamera)) DestroySceneCamera(_pvpCamera);
        if (SceneDb.Scenes.Valid(_pvpScene)) DestroyScene(_pvpScene);
        _pvpScene = _pvpCamera = _pvpPanel = _pvpList = default;
        _pvpOwner = -1;
        _pvpPresents = _pvpInputs = _pvpEnabled = 0;
        _pvpIssued = null;
        _pvpExtent = default;
        // Keep the latest view to reject delayed opens and commands after close.
    }
}
