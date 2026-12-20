using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea SheetArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale character sheet area.");
        if (view.HasValue) area.RequireSheet(view.Value);
        return area;
    }

    [UnmanagedCallersOnly]
    public static int SheetOpen(int generation, int view, long owner, long subject, byte* caption)
    {
        try { SheetArea(generation).OpenSheet(view, owner, subject, Text(caption)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetBounds(int generation, int view, int index, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            SheetArea(generation, view).SheetBounds(index).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetWindow(int generation, int view, int x, int y, int height, int page, int pressed)
    {
        try { SheetArea(generation, view).PlaceSheet(x, y, height, page, pressed); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetPick(int generation, int view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            LiveArea area = SheetArea(generation, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.PickSheet(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetClose(int generation, int view)
    {
        try { SheetArea(generation, view).ReleaseSheet(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _sheetScene, _sheetCamera, _sheetPanel, _sheetTitle;
    private readonly DbId[] _sheetControls = new DbId[5];
    private long _sheetOwner = -1, _sheetSubject = -1;
    private int _sheetView = -1, _sheetPage = -1, _sheetWidth, _sheetDefaultHeight, _sheetHeight, _sheetPresents;
    private int? _sheetIssued;
    private bool _sheetPlaced;

    internal object? CharacterSheetStats => _sheetScene.IsNull ? null : new
    {
        owner = _sheetOwner, subject = _sheetSubject, view = _sheetView, scene = _sheetScene.Value,
        camera = _sheetCamera.Value, panel = _sheetPanel.Value, title = _sheetTitle.Value,
        caption = CompassCaption(TextObjects.Of(_sheetTitle)!), vertices = TextObjects.Of(_sheetTitle)!.QuadVerts,
        page = _sheetPage, height = _sheetHeight, presents = _sheetPresents, issued = _sheetIssued,
        statistics = SheetStatistics(), entries = SheetEntriesStats(),
        buttons = _sheetControls.Select((button, index) => new
        {
            index, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
            model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button)
        }).ToArray()
    };

    internal void RequireSheet(int view)
    {
        if (view != _sheetView || !HasPlayerPanel(_sheetOwner) ||
            !SceneDb.Scenes.Valid(_sheetScene) || !SceneDb.Cameras.Valid(_sheetCamera) ||
            SceneDb.CamScene[_sheetCamera.Index] != _sheetScene || !SceneDb.Objects.Valid(_sheetPanel) ||
            SceneDb.ObjScene[_sheetPanel.Index] != _sheetScene || !SceneDb.Objects.Valid(_sheetTitle) ||
            SceneDb.ObjScene[_sheetTitle.Index] != _sheetScene)
            throw new InvalidOperationException("Stale character sheet view.");
    }

    internal void OpenSheet(int view, long owner, long subject, string caption)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view < _sheetView || view == _sheetView &&
            (_sheetScene.IsNull || owner != _sheetOwner || subject != _sheetSubject))
            throw new InvalidOperationException("Stale character sheet view.");
        if (!HasPlayerPanel(owner) || subject is < 0 or > uint.MaxValue || string.IsNullOrWhiteSpace(caption) || !GuiPass.Capturing)
            throw new InvalidDataException("Invalid character sheet owner, subject, caption or GUI state.");
        byte[] bytes = PanelTextBytes(caption);
        if (owner != _sheetOwner || subject != _sheetSubject) ReleaseSheet();
        else if (view != _sheetView) ReleaseSheetPage();
        try
        {
            if (_sheetScene.IsNull)
            {
                (_sheetScene, _sheetCamera) = MapScene("pnl_chrsht");
                _sheetPanel = PartyControl("pnl_chrsht", _sheetScene);
                _sheetControls[0] = PartyControl("ctl_btn_x", _sheetScene, _sheetPanel, "xbutton");
                _sheetControls[1] = PartyControl("ctl_chr_btn_tab1", _sheetScene, _sheetPanel, "tabs");
                _sheetControls[2] = PartyControl("ctl_chr_btn_tab2", _sheetScene, _sheetControls[1], "next");
                _sheetControls[3] = PartyControl("ctl_chr_btn_tab3", _sheetScene, _sheetControls[2], "next");
                _sheetControls[4] = PartyControl("ctl_chrsht_resiz", _sheetScene, _sheetPanel, "resizebar");
                _sheetTitle = TextObjects.Create(_sheetScene, 1);
                if (_sheetTitle.IsNull || TextSlots.SetFont(_sheetTitle, "fnt_galahad14") < 0 ||
                    TextSlots.AttachCornersToObjects(_sheetTitle, _sheetPanel, "title0", "title1") == 0 ||
                    TextObjects.Of(_sheetTitle) is not { MaxWidth: > 0, MaxHeight: > 0 })
                    throw new InvalidDataException("Missing CX character sheet title, font or corners.");
                TextSlots.SetTextWrapping(_sheetTitle, false);
                TextSlots.SetAlignment(_sheetTitle, 0);
                TextSlots.SetAlignmentVertical(_sheetTitle, .5f);
                TextSlots.SetColorDefault(_sheetTitle, 1, 1, 1, 1);
                // The backing covers the header. The resizebar hook marks the
                // bottom of the default window, well below the backing mesh.
                HitFeed.Fold();
                int p = _sheetPanel.Index;
                _sheetWidth = (int)MathF.Round((SceneDb.HitObjBMax[p].X - SceneDb.HitObjBMin[p].X) / TextObjects.UnitPerPixel);
                _sheetDefaultHeight = (int)MathF.Round(-PanelHook(_sheetPanel, "resizebar").Y / TextObjects.UnitPerPixel);
                _sheetHeight = _sheetDefaultHeight;
                if (_sheetWidth <= 0 || _sheetDefaultHeight <= 0)
                    throw new InvalidDataException("Invalid CX character sheet extent.");
            }
            (_sheetView, _sheetOwner, _sheetSubject) = (view, owner, subject);
            RequireSheet(view);
            TextSlots.SetText(_sheetTitle, bytes);
            TextSlots.RefreshDisplay(_sheetTitle);
            DbAnim.ComposeFor(_sheetTitle);
            _sheetPlaced = false;
            _sheetPresents = 0;
            _sheetIssued = null;
        }
        catch { ReleaseSheet(); throw; }
    }

    // Return the CX model's local coordinates as top-left logical pixels.
    internal Vector4 SheetBounds(int index)
    {
        Vector4 rect;
        if (index == 6) return new(0, 0, _sheetWidth, _sheetDefaultHeight);
        if (index is >= 9 and <= 15) return DetailBounds(index);
        if (index >= 16) return SheetRowBounds(index);
        if (index == 7)
        {
            Vector3 origin = PanelHook(_sheetPanel, "pages") / TextObjects.UnitPerPixel;
            rect = new(origin.X, -origin.Y, _sheetWidth - origin.X, _sheetHeight + origin.Y);
        }
        else
        {
            Vector3 lo, hi;
            if (index == 5)
            {
                Vector3 a = PanelHook(_sheetPanel, "title0"), b = PanelHook(_sheetPanel, "title1");
                lo = Vector3.Min(a, b);
                hi = Vector3.Max(a, b);
            }
            else
            {
                DbId button = index == 8 ? _sheetLevel :
                    (uint)index < _sheetControls.Length ? _sheetControls[index] : default;
                if (!SceneDb.Objects.Valid(button)) throw new ArgumentOutOfRangeException(nameof(index));
                HitFeed.Sync();
                int o = button.Index;
                lo = SceneDb.HitObjBMin[o];
                hi = SceneDb.HitObjBMax[o];
            }
            rect = new Vector4(lo.X, -hi.Y, hi.X - lo.X, hi.Y - lo.Y) / TextObjects.UnitPerPixel;
        }
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Empty CX character sheet bounds {index}: {rect}.");
        return rect;
    }

    // Gob::SetPartPosition takes a world position. CX moves the authored hook
    // and composes the control, including any children attached to the hook.
    private static unsafe void SetSheetHookY(DbId obj, string hook, float y)
    {
        Vector3 at = PanelHook(obj, hook);
        at.Y = y;
        nint shell = Facade.ObjectShell(obj);
        var set = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 39);
        fixed (byte* name = System.Text.Encoding.UTF8.GetBytes(hook + "\0"))
            if (set(shell, (nint)name, EVec.From(at), EQuat.Identity) == 0)
                throw new InvalidOperationException($"CX refused character sheet hook {hook}.");
        DbAnim.ComposeFor(obj);
    }

    internal void PlaceSheet(int x, int y, int height, int page, int pressed)
    {
        if (_detailList.IsNull || page == 0 && (_sheetCharacter.IsNull || _sheetFields.Count != SheetFieldNames.Count))
            throw new InvalidOperationException("Missing or incomplete character sheet page.");
        if (page != 0) RequireSheetEntries(page);
        if ((uint)page > 2 || (pressed == 8 ? _sheetLevel.IsNull : pressed is < -1 or > 4) ||
            height <= -PanelHook(_sheetPanel, "pages").Y / TextObjects.UnitPerPixel)
            throw new InvalidDataException("Invalid character sheet page, press or height.");
        if (height != _sheetHeight)
        {
            SetSheetHookY(_sheetPanel, "resizebar", -height * TextObjects.UnitPerPixel);
            DbAnim.ComposeFor(_sheetControls[4]);
            HitFeed.Fold();
        }
        if (!_sheetPlaced || x != SceneDb.CamViewX[_sheetCamera.Index] || y != SceneDb.CamViewY[_sheetCamera.Index] ||
            height != _sheetHeight)
        {
            DbCamera.SetViewPort(_sheetCamera, x, y, _sheetWidth, height);
            DbCamera.SetPosition(_sheetCamera, new Vector3(0, -height * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_sheetCamera.Index]);
            PlaceSheetDetails(x, y, height);
            if (page != 0) PlaceSheetRows(x, y, height);
            _sheetPresents = 0;
            _sheetIssued = null;
        }
        if (!_sheetLevel.IsNull) SetScrollClip(_sheetLevel, pressed == 8 ? "down" : "up");
        SetScrollClip(_sheetControls[0], pressed == 0 ? "down" : "up");
        for (int tab = 1; tab <= 3; ++tab)
        {
            string clip = tab == page + 1 ? (pressed == tab ? "checkeddown" : "checkedup")
                                          : (pressed == tab ? "uncheckeddown" : "uncheckedup");
            SetScrollClip(_sheetControls[tab], clip);
        }
        (_sheetPage, _sheetHeight, _sheetPlaced) = (page, height, true);
    }

    internal int PickSheet(int x, int y)
    {
        if (!_sheetPlaced || _sheetPresents == 0) return -1;
        DbId hit = CastPanel(_sheetScene, _sheetCamera, x, y, out int part);
        if (!hit.IsNull && hit == _sheetControls[4]) return 4;
        int detail = PickSheetDetails(x, y, hit, part);
        if (detail >= 0) return detail;
        int row = PickSheetRow(x, y, hit, part);
        if (row >= 0) return row;
        if (hit.IsNull) return -1;
        if (hit == _sheetLevel || hit == _sheetLevelCaption) return 8;
        if (hit == _sheetTitle || (hit == _sheetPanel && part == DbAnim.PartByName(_sheetPanel, "plane37"))) return 5;
        return Array.IndexOf(_sheetControls, hit);
    }

    private void RequestSheetView()
    {
        if (!_sheetPlaced) return;
        RequireSheet(_sheetView);
        for (int i = 0; i < _sheetControls.Length; ++i)
        {
            DbId id = _sheetControls[i], parent = i is 2 or 3 ? _sheetControls[i - 1] : _sheetPanel;
            if (!SceneDb.Objects.Valid(id) || SceneDb.ObjScene[id.Index] != _sheetScene ||
                SceneDb.ObjAttachTo[id.Index] != parent)
                throw new InvalidOperationException($"Detached character sheet control {i}.");
        }
        RequireDetails(_sheetPage, false);
        RequestSheetDrag();
        RequestGuiView(_sheetScene, _sheetCamera);
        // SeamDraw visits views in submission order. Put the clipped text
        // over its parent page, as for the board in the map panel.
        // An unselected skill or feat has a valid empty document for picking.
        // Its panel and scrollbar submit normally, with no text layer to draw.
        if (_detailHeight > 0 && EditSelect.Total(DetailDocument) > 0) RequestGuiView(_detailScene, _detailCamera);
        if (_sheetPage != 0) RequestRowView();
    }

    private void ReleaseSheetPage()
    {
        _sheetPlaced = false;
        ReleaseSheetRows();
        ReleaseSheetDetails();
        ReleaseStatistics();
        if (SceneDb.Objects.Valid(_sheetEntries)) DestroyModelObject(_sheetEntries);
        _sheetEntries = default;
        _sheetPage = _sheetEntryKind = _sheetEntryId = _sheetDefinition = -1;
        _descriptionHeight = _descriptionInset = 0;
    }

    internal void ReleaseSheet()
    {
        ReleaseSheetPage();
        if (SceneDb.Objects.Valid(_sheetTitle)) TextObjects.Destroy(_sheetTitle);
        for (int i = _sheetControls.Length - 1; i >= 0; --i)
        {
            if (SceneDb.Objects.Valid(_sheetControls[i])) DestroyModelObject(_sheetControls[i]);
            _sheetControls[i] = default;
        }
        if (SceneDb.Objects.Valid(_sheetPanel)) DestroyModelObject(_sheetPanel);
        if (SceneDb.Cameras.Valid(_sheetCamera)) DestroySceneCamera(_sheetCamera);
        if (SceneDb.Scenes.Valid(_sheetScene)) DestroyScene(_sheetScene);
        _sheetTitle = _sheetPanel = _sheetCamera = _sheetScene = default;
        _sheetOwner = _sheetSubject = -1;
        _sheetWidth = _sheetDefaultHeight = _sheetHeight = _sheetPresents = 0;
        _sheetIssued = null;
        // Keep the last view so delayed calls cannot reopen a retired target.
    }
}
