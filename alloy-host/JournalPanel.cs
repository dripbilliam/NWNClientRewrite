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
    private static LiveArea JournalArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale journal area.");
        if (view.HasValue) area.RequireJournal(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalOpen(int generation, int view, long owner, int page, int* titleRef)
    {
        try
        {
            if (titleRef == null) throw new ArgumentNullException(nameof(titleRef));
            *titleRef = JournalArea(generation).OpenJournal(view, owner, page);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            JournalArea(generation, view).JournalBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalWindow(int generation, int view, int x, int y, int pressed, int hover, int sort, byte* caption)
    {
        try { JournalArea(generation, view).PlaceJournal(x, y, pressed, hover, sort, Text(caption)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalPick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var area = JournalArea(generation, view);
            *hit = area.CameraPresented && _window?.Aligned == true ? area.PickJournal(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalClose(int generation, int view)
    {
        try { JournalArea(generation, view).ReleaseJournal(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _journalScene, _journalCamera, _journalPanel, _journalTitle;
    private readonly DbId[] _journalButtons = new DbId[4];
    private long _journalOwner = -1;
    private int _journalView = -1, _journalPage = -1, _journalTitleRef = -1, _journalPresents;
    private int? _journalIssued;
    private bool _journalPlaced;
    private Vector4 _journalExtent;

    internal object? JournalStats => _journalScene.IsNull ? null : new
    {
        owner = _journalOwner, view = _journalView, scene = _journalScene.Value, camera = _journalCamera.Value,
        panel = _journalPanel.Value, title = _journalTitle.Value, titleRef = _journalTitleRef,
        vertices = TextObjects.Of(_journalTitle)!.QuadVerts, caption = CompassCaption(TextObjects.Of(_journalTitle)!),
        page = _journalPage, presents = _journalPresents, issued = _journalIssued,
        body = JournalPageStats, rows = JournalRowsStats, rail = _journalRail.Stats,
        buttons = _journalButtons.Select((button, index) => new
        {
            index, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
            model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button)
        }).ToArray()
    };

    internal void RequireJournal(int view)
    {
        if (view != _journalView || !HasPlayerPanel(_journalOwner) ||
            !SceneDb.Scenes.Valid(_journalScene) || !SceneDb.Cameras.Valid(_journalCamera) ||
            SceneDb.CamScene[_journalCamera.Index] != _journalScene || !SceneDb.Objects.Valid(_journalPanel) ||
            SceneDb.ObjScene[_journalPanel.Index] != _journalScene || !SceneDb.Objects.Valid(_journalTitle) ||
            SceneDb.ObjScene[_journalTitle.Index] != _journalScene || SceneDb.ObjAttachTo[_journalTitle.Index] != _journalPanel)
            throw new InvalidOperationException("Stale journal view.");
        for (int i = 0; i < _journalButtons.Length; i++)
        {
            var button = _journalButtons[i];
            DbId parent = i > 1 ? _journalButtons[i - 1] : _journalPanel;
            if (!SceneDb.Objects.Valid(button) || SceneDb.ObjScene[button.Index] != _journalScene ||
                SceneDb.ObjAttachTo[button.Index] != parent)
                throw new InvalidOperationException($"Detached journal control {i}.");
        }
    }

    private static string JournalName(GffStruct obj, string key) =>
        obj.Get(key)?.Text is { Length: > 0 } name ? name : throw new InvalidDataException($"Missing journal {key}.");

    private static float JournalNumber(GffStruct obj, string key) =>
        obj.Get(key)?.Real is double value && float.IsFinite((float)value) ? (float)value :
            throw new InvalidDataException($"Invalid journal {key}.");

    private void CreateJournalHeader()
    {
        byte[] bytes = _resources.Read("jnl_panel", 2047) ?? throw new InvalidDataException("Missing jnl_panel.gui.");
        if (Gff.TryParse(bytes, out string? why) is not { FileType: "GUI " } gui)
            throw new InvalidDataException($"Invalid jnl_panel.gui: {why}");
        GffStruct root = gui.Top;
        string tag = JournalName(root, "Obj_Tag");
        string model = JournalName(root, "Obj_ResRef");
        if (!model.Equals("pnl_jnl_panel", StringComparison.OrdinalIgnoreCase) || root.Get("Obj_Type")?.Integer != 3 ||
            root.Get("Obj_ChildList") is not { Type: Gff.FieldType.List } children)
            throw new InvalidDataException("Missing journal panel or controls.");
        var controls = children.List.ToDictionary(c => JournalName(c, "Obj_Tag"), StringComparer.OrdinalIgnoreCase);
        if (!controls.TryGetValue("XButton", out var close) || close.Get("Obj_Type")?.Integer != 1 ||
            !JournalName(close, "Obj_ResRef").Equals("ctl_btn_x", StringComparison.OrdinalIgnoreCase) ||
            !controls.TryGetValue("Title", out var title) || title.Get("Obj_Type")?.Integer != 5 ||
            title.Get("Obj_Caption")?.Struct is not { } label ||
            label.Get("Obj_StrRef")?.Integer is not long titleRef || titleRef is < 0 or > int.MaxValue ||
            !tag.Equals(JournalName(close, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
            !tag.Equals(JournalName(title, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Invalid journal title or close control.");
        _journalTitleRef = (int)titleRef;
        (_journalScene, _journalCamera) = MapScene(model);
        _journalPanel = PartyControl(model, _journalScene);

        // Both GFF children ride the model root. CX applies their authored
        // offsets on each compose through its translate attachment.
        int anchor = DbAnim.PartByName(_journalPanel, JournalName(title, "Obj_Parent_Hook"));
        float width = JournalNumber(title, "Obj_Label_Width"), height = JournalNumber(title, "Obj_Label_Height");
        _journalTitle = TextObjects.Create(_journalScene, 1);
        if (anchor < 0 || width <= 0 || height <= 0 || _journalTitle.IsNull ||
            TextSlots.SetFont(_journalTitle, JournalName(label, "AurString_Font")) < 0)
            throw new InvalidDataException("Missing journal caption anchor, size or font.");
        TextSlots.AttachToPart(_journalTitle, _journalPanel, anchor, 1);
        if (TextSlots.SetPositionOffset(_journalTitle, new(JournalNumber(title, "Obj_Label_X"),
                JournalNumber(title, "Obj_Label_Y"), JournalNumber(title, "Obj_Label_Z"))) == 0)
            throw new InvalidDataException("CX refused the journal title attachment.");
        TextSlots.SetMaxWidth(_journalTitle, width);
        TextSlots.SetMaxHeight(_journalTitle, height);
        TextSlots.SetAlignment(_journalTitle, JournalNumber(label, "AurString_AlignH"));
        TextSlots.SetAlignmentVertical(_journalTitle, JournalNumber(label, "AurString_AlignV"));
        TextSlots.SetColorDefault(_journalTitle, JournalNumber(label, "AurString_ColorR"), JournalNumber(label, "AurString_ColorG"),
            JournalNumber(label, "AurString_ColorB"), JournalNumber(label, "AurString_ColorA"));
        TextSlots.SetTextWrapping(_journalTitle, false);
        DbAnim.ComposeFor(_journalTitle);

        int hook = DbAnim.PartByName(_journalPanel, JournalName(close, "Obj_Parent_Hook"));
        if (hook < 0) throw new InvalidDataException("Missing journal close anchor.");
        DbId x = _journalButtons[0] = PartyControl(JournalName(close, "Obj_ResRef"), _journalScene);
        ObjectSlots.AttachAt(x, Facade.ObjectShell(x), _journalPanel, hook, SceneDb.AttachTranslate);
        if (TextSlots.SetPositionOffset(x, new(JournalNumber(close, "Obj_X"), JournalNumber(close, "Obj_Y"),
                JournalNumber(close, "Obj_Z"))) == 0)
            throw new InvalidDataException("CX refused the journal close attachment.");
        DbAnim.ComposeFor(x);
        _journalButtons[1] = PartyControl("ctl_jnl_btn_tab", _journalScene, _journalPanel, "tabs");
        _journalButtons[2] = PartyControl("ctl_jnl_btn_tab2", _journalScene, _journalButtons[1], "next");
        _journalButtons[3] = PartyControl("ctl_jnl_btn_tab3", _journalScene, _journalButtons[2], "next");
    }

    private void JournalClips(int pressed)
    {
        SetScrollClip(_journalButtons[0], pressed == 0 ? "down" : "up");
        for (int tab = 1; tab <= 3; tab++)
            SetScrollClip(_journalButtons[tab], tab == _journalPage + 1
                ? (pressed == tab ? "checkeddown" : "checkedup")
                : (pressed == tab ? "uncheckeddown" : "uncheckedup"));
    }

    internal int OpenJournal(int view, long owner, int page)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view < _journalView || view == _journalView &&
            (_journalScene.IsNull || owner != _journalOwner || page != _journalPage))
            throw new InvalidOperationException("Stale journal view.");
        if (!HasPlayerPanel(owner) || !GuiPass.Capturing || (uint)page > 3)
            throw new InvalidDataException("Invalid journal owner, page or GUI state.");
        if (_journalOwner != owner) ReleaseJournal();
        try
        {
            if (_journalScene.IsNull) CreateJournalHeader();
            if (_journalView == view) { RequireJournal(view); return _journalTitleRef; }
            RetireJournalContent();
            (_journalView, _journalOwner, _journalPage) = (view, owner, page);
            RequireJournal(view);
            JournalClips(-1);
            HitFeed.Fold();
            // Include all three authored tab meshes, even beyond the backing.
            Vector3 lo = SceneDb.HitObjBMin[_journalPanel.Index], hi = SceneDb.HitObjBMax[_journalPanel.Index];
            foreach (DbId id in _journalButtons)
            {
                lo = Vector3.Min(lo, SceneDb.HitObjBMin[id.Index]);
                hi = Vector3.Max(hi, SceneDb.HitObjBMax[id.Index]);
            }
            float unit = TextObjects.UnitPerPixel;
            _journalExtent = new(MathF.Round(lo.X / unit), MathF.Round(-hi.Y / unit),
                MathF.Round((hi.X - lo.X) / unit), MathF.Round((hi.Y - lo.Y) / unit));
            if (!float.IsFinite(_journalExtent.LengthSquared()) || _journalExtent.Z <= 0 || _journalExtent.W <= 0)
                throw new InvalidDataException("Invalid CX journal extent.");
            OpenJournalPage();
            _journalPlaced = false;
            _journalPresents = 0;
            _journalIssued = null;
            return _journalTitleRef;
        }
        catch { ReleaseJournal(); throw; }
    }

    internal Vector4 JournalBounds(int slot)
    {
        if (slot == 5) return new(0, 0, _journalExtent.Z, _journalExtent.W);
        if (slot is >= 7 and <= 10 or 12 or 16) return JournalPageBounds(slot);
        if (slot is >= 17 and <= 22) return JournalRailBounds(slot - 16);
        if (slot >= 32) return JournalRowBounds(slot - 32);
        Vector4 rect;
        if (slot == 6)
        {
            Vector3 pages = PanelHook(_journalPanel, "pages") / TextObjects.UnitPerPixel;
            return new(pages.X - _journalExtent.X, -pages.Y - _journalExtent.Y, _journalExtent.Z, _journalExtent.W);
        }
        if (slot == 4)
        {
            var doc = TextObjects.Of(_journalTitle)!;
            Vector3 pos = SceneDb.ObjPos[_journalTitle.Index];
            rect = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        }
        else
        {
            if ((uint)slot >= _journalButtons.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            HitFeed.Sync();
            int id = _journalButtons[slot].Index;
            Vector3 lo = SceneDb.HitObjBMin[id], hi = SceneDb.HitObjBMax[id];
            rect = new Vector4(lo.X, -hi.Y, hi.X - lo.X, hi.Y - lo.Y) / TextObjects.UnitPerPixel;
        }
        rect.X -= _journalExtent.X;
        rect.Y -= _journalExtent.Y;
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Empty CX journal bounds {slot}: {rect}.");
        return rect;
    }

    internal void PlaceJournal(int x, int y, int pressed, int hover, int sort, string caption)
    {
        if (pressed is not (>= -1 and <= 3 or >= 7 and <= 10) || string.IsNullOrWhiteSpace(caption))
            throw new InvalidDataException("Invalid journal caption or button state.");
        if (!_journalPlaced || CompassCaption(TextObjects.Of(_journalTitle)!) != caption)
        {
            TextSlots.SetText(_journalTitle, PanelTextBytes(caption));
            TextSlots.RefreshDisplay(_journalTitle);
            DbAnim.ComposeFor(_journalTitle);
        }
        if (!_journalPlaced || x != SceneDb.CamViewX[_journalCamera.Index] || y != SceneDb.CamViewY[_journalCamera.Index])
        {
            DbCamera.SetViewPort(_journalCamera, x, y, (int)_journalExtent.Z, (int)_journalExtent.W);
            DbCamera.SetPosition(_journalCamera, new(_journalExtent.X * TextObjects.UnitPerPixel,
                -(_journalExtent.Y + _journalExtent.W) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_journalCamera.Index]);
            _journalPresents = 0;
            _journalIssued = null;
        }
        JournalClips(pressed);
        PlaceJournalPage(pressed, hover, sort);
        if (_journalPage != 2) PlaceJournalRows(x, y);
        _journalPlaced = true;
    }

    internal int PickJournal(int x, int y)
    {
        if (!_journalPlaced || _journalPresents == 0) return -1;
        var hit = CastPanel(_journalScene, _journalCamera, x, y, out int part);
        if (_journalPage != 2)
        {
            int rail = JournalRailPick(hit, part);
            if (rail >= 0) return rail;
            int row = PickJournalRow(x, y);
            if (row >= 0) return 32 + row;
            if (JournalRowViewportHit(x, y)) return 16;
        }
        if (hit.IsNull) return -1;
        int control = PickJournalPage(hit);
        if (control >= 0) return control;
        if (hit == _journalTitle || hit == _journalPanel && part == DbAnim.PartByName(_journalPanel, "plane80"))
            return 4;
        return Array.IndexOf(_journalButtons, hit);
    }

    private void RequestJournalView()
    {
        if (!_journalPlaced) return;
        RequireJournal(_journalView);
        RequireJournalPage();
        RequestGuiView(_journalScene, _journalCamera);
        if (_journalPage != 2) RequestJournalRows();
    }

    private void RetireJournalContent()
    {
        _journalPlaced = false;
        ReleaseJournalRows();
        _journalRail.Release();
        ReleaseJournalPage();
    }

    internal void ReleaseJournal()
    {
        RetireJournalContent();
        if (SceneDb.Objects.Valid(_journalTitle)) TextObjects.Destroy(_journalTitle);
        for (int i = _journalButtons.Length - 1; i >= 0; --i)
        {
            if (SceneDb.Objects.Valid(_journalButtons[i])) DestroyModelObject(_journalButtons[i]);
            _journalButtons[i] = default;
        }
        if (SceneDb.Objects.Valid(_journalPanel)) DestroyModelObject(_journalPanel);
        if (SceneDb.Cameras.Valid(_journalCamera)) DestroySceneCamera(_journalCamera);
        if (SceneDb.Scenes.Valid(_journalScene)) DestroyScene(_journalScene);
        _journalPanel = _journalCamera = _journalScene = _journalTitle = default;
        _journalOwner = -1;
        _journalPage = _journalTitleRef = -1;
        _journalExtent = default;
        _journalPresents = 0;
        _journalIssued = null;
        // Retain _journalView to reject delayed requests after close.
    }
}
