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
    private static LiveArea InviteArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale party invitation area.");
        if (view.HasValue) area.RequireInvite(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int InviteOpen(int generation, int view, long owner, long inviter, int notice)
    {
        try { InviteArea(generation).OpenInvite(view, owner, inviter, notice); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int InviteRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = InviteArea(generation, view).InviteLabelRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int InviteLabel(int generation, int view, int slot, byte* text)
    {
        try { InviteArea(generation, view).SetInviteLabel(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int InviteWindow(int generation, int view, int x, int y, int pressed, int hover, int checkedState, int pending)
    {
        try { InviteArea(generation, view).PlaceInvite(x, y, pressed, hover, InputBit(checkedState), InputBit(pending)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int InvitePick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var area = InviteArea(generation, view);
            *hit = area.CameraPresented && _window?.Aligned == true ? area.PickInvite(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int InviteBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            InviteArea(generation, view).InviteBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int InviteClose(int generation, int view)
    {
        try { InviteArea(generation, view).ReleaseInvite(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private static readonly string[] InviteTags = ["OkButton", "CancelButton", "RejectButton", "DisablePartyInviteCheck"];
    private static readonly int[] InviteLabels = [0, 1, 2, 4, 5];
    private readonly DbId[] _inviteButtons = new DbId[4], _inviteLabels = new DbId[6];
    private readonly int[] _inviteRefs = new int[6];
    private DbId _inviteScene, _inviteCamera, _invitePanel;
    private Vector4 _inviteExtent;
    private int _inviteView = -1, _inviteNotice = -1, _invitePresents;
    private long _inviteOwner = -1, _inviteFrom = -1;
    private bool _invitePlaced, _inviteChecked, _invitePending;
    private int? _inviteIssued;

    internal void RequireInvite(int view)
    {
        if (view != _inviteView || !HasPlayerPanel(_inviteOwner) ||
            !SceneDb.Scenes.Valid(_inviteScene) || !SceneDb.Cameras.Valid(_inviteCamera) ||
            SceneDb.CamScene[_inviteCamera.Index] != _inviteScene || !SceneDb.Objects.Valid(_invitePanel) ||
            SceneDb.ObjScene[_invitePanel.Index] != _inviteScene)
            throw new InvalidOperationException("Stale party invitation.");
        foreach (DbId button in _inviteButtons)
            RequireAttached(button, _invitePanel);
        foreach (int slot in InviteLabels)
            RequireAttached(_inviteLabels[slot], slot == 4 ? _invitePanel : _inviteButtons[slot == 5 ? 3 : slot]);

        void RequireAttached(DbId child, DbId parent)
        {
            if (!SceneDb.Objects.Valid(child) || SceneDb.ObjScene[child.Index] != _inviteScene ||
                SceneDb.ObjAttachTo[child.Index] != parent)
                throw new InvalidOperationException("Detached party invitation control.");
        }
    }

    internal void OpenInvite(int view, long owner, long inviter, int notice)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view < _inviteView || inviter is < 0 or 0x7f000000 or > uint.MaxValue || notice < 0 ||
            !HasPlayerPanel(owner) || !GuiPass.Capturing)
            throw new InvalidOperationException("Invalid party invitation admission.");
        if (view == _inviteView)
        {
            RequireInvite(view);
            if (owner != _inviteOwner || inviter != _inviteFrom || notice != _inviteNotice)
                throw new InvalidOperationException("Changed identity on the same party invitation.");
            return;
        }
        ReleaseInvite();
        try
        {
            _inviteOwner = owner;
            _inviteFrom = inviter;
            _inviteNotice = notice;
            _inviteView = view;
            CreateInvitePanel();
            RequireInvite(view);
        }
        catch { ReleaseInvite(); throw; }
    }

    private void CreateInvitePanel()
    {
        GffStruct root = JournalGui("party_invitation");
        string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
        if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_util_ok", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Invalid party invitation root.");
        var controls = JournalChildren(root);
        // DbCamera.DepthRange checks the original uppercase name for this front-layer scene.
        (_inviteScene, _inviteCamera) = MapScene(model.ToUpperInvariant());
        _invitePanel = PartyControl(model, _inviteScene);
        for (int slot = 0; slot < _inviteButtons.Length; ++slot)
        {
            bool check = slot == 3;
            if (!controls.TryGetValue(InviteTags[slot], out var source) ||
                !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                source.Get("Obj_Type")?.Integer != (check ? 2 : 9))
                throw new InvalidDataException($"Missing party invitation control {InviteTags[slot]}.");
            string name = JournalName(source, "Obj_ResRef");
            if (!name.Equals(check ? "ctl_btn_xch" : "ctl_btn_pre_118", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Invalid party invitation control {name}.");
            DbId button = _inviteButtons[slot] = PartyControl(name, _inviteScene);
            int part = JournalAnchor(_invitePanel, JournalName(source, "Obj_Parent_Hook"));
            ObjectSlots.AttachAt(button, Facade.ObjectShell(button), _invitePanel, part, SceneDb.AttachTranslate);
            PvpOffset(button, source, "Obj_");
            SetScrollClip(button, check ? "uncheckedup" : "up");
            if (!check) CreateInviteLabel(slot, source, button);
            else
            {
                if (!JournalChildren(source).TryGetValue("TGuiLabel", out var nested) ||
                    !JournalName(nested, "Obj_Parent").Equals(InviteTags[slot], StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Missing party invitation checkbox label.");
                CreateInviteLabel(5, nested, button);
            }
        }
        if (!controls.TryGetValue("MessageLabel", out var message) ||
            !parent.Equals(JournalName(message, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Missing party invitation message.");
        CreateInviteLabel(4, message, _invitePanel);
        HitFeed.Fold();
        Vector4 box = SheetBox(SceneDb.HitObjBMin[_invitePanel.Index], SceneDb.HitObjBMax[_invitePanel.Index]);
        _inviteExtent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
        if (!float.IsFinite(_inviteExtent.LengthSquared()) || _inviteExtent.Z <= 0 || _inviteExtent.W <= 0)
            throw new InvalidDataException("Invalid party invitation panel bounds.");
    }

    private void CreateInviteLabel(int slot, GffStruct source, DbId parent)
    {
        if (source.Get("Obj_Caption")?.Struct is not { } caption ||
            caption.Get("Obj_StrRef")?.Integer is not long reference ||
            (slot == 4 ? reference != uint.MaxValue : reference is < 0 or > int.MaxValue))
            throw new InvalidDataException($"Invalid party invitation caption {slot}.");
        // The game supplies invitation-specific strings for generic OK, Cancel and the tokenized message.
        _inviteRefs[slot] = slot switch { 0 => 0x104d6, 1 => 0x1051a, 4 => 0x104d8, _ => (int)reference };
        DbId text = _inviteLabels[slot] = TextObjects.Create(_inviteScene, 1);
        ConfigureDialogText(text, source, caption, parent, slot >= 3, slot == 4);
    }

    // Captions on the installed utility dialogs are either freestanding
    // label rectangles or the control model's own text0 / text1 hooks.
    private static void ConfigureDialogText(DbId text, GffStruct source, GffStruct caption, DbId parent, bool label, bool wrap)
    {
        if (text.IsNull || TextSlots.SetFont(text, JournalName(caption, "AurString_Font")) < 0)
            throw new InvalidDataException($"Missing utility dialog label or font {JournalName(source, "Obj_Tag")}.");
        if (!label)
        {
            if (DbAnim.PartByName(parent, "text0") < 0 || DbAnim.PartByName(parent, "text1") < 0 ||
                TextSlots.AttachCornersToObjects(text, parent, "text0", "text1") == 0 ||
                TextObjects.Of(text) is not { MaxWidth: > 0, MaxHeight: > 0 })
                throw new InvalidDataException($"Missing utility dialog button caption hooks {JournalName(source, "Obj_Tag")}.");
        }
        else
        {
            float width = JournalNumber(source, "Obj_Label_Width"), height = JournalNumber(source, "Obj_Label_Height");
            if (source.Get("Obj_Type")?.Integer != 5 || width <= 0 || height <= 0)
                throw new InvalidDataException($"Invalid utility dialog text box {JournalName(source, "Obj_Tag")}.");
            TextSlots.AttachToPart(text, parent, JournalAnchor(parent, JournalName(source, "Obj_Parent_Hook")), 1);
            PvpOffset(text, source, "Obj_Label_");
            TextSlots.SetMaxWidth(text, width);
            TextSlots.SetMaxHeight(text, height);
        }
        TextSlots.SetTextWrapping(text, wrap);
        TextSlots.SetAlignment(text, JournalNumber(caption, "AurString_AlignH"));
        TextSlots.SetAlignmentVertical(text, JournalNumber(caption, "AurString_AlignV"));
        TextSlots.SetColorDefault(text, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
            JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
        DbAnim.ComposeFor(text);
    }

    internal int InviteLabelRef(int slot)
    {
        if (!InviteLabels.Contains(slot)) throw new ArgumentOutOfRangeException(nameof(slot));
        return _inviteRefs[slot];
    }

    internal void SetInviteLabel(int slot, string value)
    {
        if (!InviteLabels.Contains(slot) || string.IsNullOrWhiteSpace(value))
            throw new InvalidDataException($"Invalid party invitation caption {slot}.");
        DbId label = _inviteLabels[slot];
        byte[] payload = PanelTextBytes(value);
        var doc = TextObjects.Of(label)!;
        if (EditSelect.Joined(doc).SequenceEqual(payload)) return;
        TextSlots.SetText(label, payload);
        if (!EditSelect.Joined(doc).SequenceEqual(payload))
            throw new InvalidDataException($"Incomplete party invitation caption {slot}.");
        TextSlots.RefreshDisplay(label);
        if (slot == 4) TextObjects.ShowAsManyLines(doc);
        DbAnim.ComposeFor(label);
    }

    internal void PlaceInvite(int x, int y, int pressed, int hover, bool check, bool pending)
    {
        if (pressed is < -1 or > 3 || hover is < -1 or > 3)
            throw new InvalidDataException("Invalid party invitation pointer state.");
        foreach (int slot in InviteLabels)
            if (TextObjects.Of(_inviteLabels[slot]) is not { LineCount: > 0 })
                throw new InvalidDataException($"Missing party invitation caption {slot}.");
        if (!_invitePlaced || x != SceneDb.CamViewX[_inviteCamera.Index] || y != SceneDb.CamViewY[_inviteCamera.Index])
        {
            DbCamera.SetViewPort(_inviteCamera, x, y, (int)_inviteExtent.Z, (int)_inviteExtent.W);
            DbCamera.SetPosition(_inviteCamera, new(_inviteExtent.X * TextObjects.UnitPerPixel,
                -(_inviteExtent.Y + _inviteExtent.W) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_inviteCamera.Index]);
            _invitePresents = 0;
            _inviteIssued = null;
        }
        for (int slot = 0; slot < 3; ++slot)
            SetScrollClip(_inviteButtons[slot], pending ? "disabled" : pressed == slot ? "down" :
                hover == slot ? "hilite" : "up");
        SetScrollClip(_inviteButtons[3], check
            ? pressed == 3 ? "checkeddown" : hover == 3 ? "checkedhilite" : "checkedup"
            : pressed == 3 ? "uncheckeddown" : hover == 3 ? "hilite" : "uncheckedup");
        if (!_invitePlaced) HitFeed.Fold();
        _inviteChecked = check;
        _invitePending = pending;
        _invitePlaced = true;
    }

    internal Vector4 InviteBounds(int slot)
    {
        if ((uint)slot > 6) throw new ArgumentOutOfRangeException(nameof(slot));
        if (slot == 6) return new(0, 0, _inviteExtent.Z, _inviteExtent.W);
        Vector4 rect;
        if (slot < 4)
        {
            HitFeed.Sync();
            int button = _inviteButtons[slot].Index;
            rect = SheetBox(SceneDb.HitObjBMin[button], SceneDb.HitObjBMax[button]);
        }
        else
        {
            DbId text = _inviteLabels[slot];
            var doc = TextObjects.Of(text)!;
            Vector3 pos = SceneDb.ObjPos[text.Index];
            rect = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        }
        rect.X -= _inviteExtent.X;
        rect.Y -= _inviteExtent.Y;
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Empty party invitation bounds {slot}.");
        return rect;
    }

    internal int PickInvite(int x, int y)
    {
        if (!_invitePlaced || _invitePresents == 0) return -1;
        DbId hit = CastPanel(_inviteScene, _inviteCamera, x, y, out _);
        if (hit.IsNull) return -1;
        if (hit == _invitePanel) return 6;
        if (hit == _inviteLabels[5]) return 3;
        foreach (int slot in InviteLabels)
            if (hit == _inviteLabels[slot]) return slot;
        return Array.IndexOf(_inviteButtons, hit);
    }

    private void RequestInviteView()
    {
        if (!_invitePlaced) return;
        RequireInvite(_inviteView);
        RequestGuiView(_inviteScene, _inviteCamera);
    }

    private int InviteRecipe(DbId model)
        => _invitePlaced && _invitePresents > 0 ? ResidentPanelRecipe(model) : -1;

    internal object? InviteStats => _inviteScene.IsNull ? null : new
    {
        owner = _inviteOwner, inviter = _inviteFrom, notice = _inviteNotice, view = _inviteView,
        scene = _inviteScene.Value, camera = _inviteCamera.Value, panel = _invitePanel.Value,
        x = SceneDb.CamViewX[_inviteCamera.Index], y = SceneDb.CamViewY[_inviteCamera.Index],
        recipe = InviteRecipe(_invitePanel), presents = _invitePresents, issued = _inviteIssued,
        checkedState = _inviteChecked, pending = _invitePending,
        buttons = _inviteButtons.Select((button, slot) => new
        {
            slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
            model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button),
            enabled = slot == 3 || !_invitePending, recipe = InviteRecipe(button)
        }).ToArray(),
        labels = InviteLabels.Select(slot =>
        {
            var text = _inviteLabels[slot];
            var doc = TextObjects.Of(text)!;
            return new
            {
                slot, text = text.Value, parent = SceneDb.ObjAttachTo[text.Index].Value,
                labelRef = _inviteRefs[slot], caption = PanelTextString(EditSelect.Joined(doc)), vertices = doc.QuadVerts
            };
        }).ToArray()
    };

    internal void ReleaseInvite()
    {
        _invitePlaced = false;
        foreach (DbId label in _inviteLabels)
            if (SceneDb.Objects.Valid(label)) TextObjects.Destroy(label);
        foreach (DbId button in _inviteButtons)
            if (SceneDb.Objects.Valid(button)) DestroyModelObject(button);
        Array.Clear(_inviteLabels);
        Array.Clear(_inviteButtons);
        Array.Clear(_inviteRefs);
        if (SceneDb.Objects.Valid(_invitePanel)) DestroyModelObject(_invitePanel);
        if (SceneDb.Cameras.Valid(_inviteCamera)) DestroySceneCamera(_inviteCamera);
        if (SceneDb.Scenes.Valid(_inviteScene)) DestroyScene(_inviteScene);
        _inviteScene = _inviteCamera = _invitePanel = default;
        _inviteChecked = _invitePending = false;
        _inviteOwner = _inviteFrom = -1;
        _inviteNotice = -1;
        _invitePresents = 0;
        _inviteIssued = null;
        _inviteExtent = default;
        // Keep the last view to reject delayed reopens and commands after close.
    }
}
