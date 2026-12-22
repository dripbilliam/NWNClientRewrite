using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea MapArea(int generation, int view, bool open = false)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation || view < 0)
            throw new InvalidOperationException("Stale map session.");
        if (!open) area.RequireMap(view);
        return area;
    }

    [UnmanagedCallersOnly]
    public static int MapDrag(int generation, int view, int x, int y, int width, int height)
    {
        try { MapArea(generation, view).MoveMapDrag(x, y, width, height); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapPanel(int generation, int view, long owner, byte* frame, int columns, int rows, int pixels)
    {
        try
        {
            var area = MapArea(generation, view, open: true);
            if (!area.HasPlayerPanel(owner)) throw new InvalidOperationException("Stale map player.");
            area.OpenMap(view, Text(frame), columns, rows, pixels);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapBounds(int generation, int view, byte* model, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            MapArea(generation, view).MapBounds(Text(model)).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapViewport(int generation, int view, int x, int y, int panX, int panY)
    {
        try { MapArea(generation, view).PlaceMap(x, y, panX, panY); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapTile(int generation, int view, int index, byte* texture, int orientation)
    {
        try { MapArea(generation, view).SetMapTile(index, Text(texture), orientation); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapButton(int generation, int view, byte* model, byte* clip)
    {
        try { MapArea(generation, view).SetMapButton(Text(model), Text(clip)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapPin(int generation, int view, int kind, long reference, double x, double y, byte* clip)
    {
        try { MapArea(generation, view).SetMapPin(kind, reference, (float)x, (float)y, Text(clip)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapPlayer(int generation, int view, double x, double y, double heading)
    {
        try { MapArea(generation, view).SetMapPlayer((float)x, (float)y, (float)heading); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int MapBar(int generation, int view, int horizontal, double sizeTime, double thumbTime, int offset)
    {
        try { MapArea(generation, view).SetMapBar(horizontal, (float)sizeTime, (float)thumbTime, offset); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PickMap(int generation, int view, int px, int py, byte* dst, int capacity)
    {
        try
        {
            var area = MapArea(generation, view);
            Write(dst, capacity, area.CameraPresented && _window?.Aligned == true ? area.PickMap(px, py) : "");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CloseMap(int generation, int view)
    {
        try { MapArea(generation, view).ReleaseMapPanel(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Two ordinary no-BSP GUI cameras. CX clips the map's cells and markers to
    // the inner viewport while the title, buttons and pan indicators stay fixed.
    private DbId _mapScene, _mapCamera, _mapFrame, _mapBoard, _mapEye, _mapPlayer;
    private readonly Dictionary<string, DbId> _mapButtons = new(StringComparer.Ordinal);
    private readonly Dictionary<int, DbId> _mapTiles = new();
    private readonly Dictionary<(int Kind, uint Id), DbId> _mapPins = new();
    private readonly DbId[] _mapBars = new DbId[2];
    private int _mapView = -1, _mapPixels;
    private long _mapOwner = -1;
    private int _mapAdmission;

    private int _mapPresents;
    internal object? MapStats => _mapScene.IsNull ? null : new
    {
        view = _mapView, owner = _mapOwner, pixels = _mapPixels, frame = SceneDb.ObjModel[_mapFrame.Index]!.Name,
        scene = _mapScene.Value, camera = _mapCamera.Value, board = _mapBoard.Value, eye = _mapEye.Value,
        tiles = _mapTiles.Count, indices = _mapTiles.Keys.ToArray(), pins = _mapPins.Count, player = _mapPlayer.Value,
        drag = MapDragStats(),
        presents = _mapPresents, issued = _pinDragScene.IsNull && !_storePlaced && !_barterPlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && _tipScene.IsNull && !_notePlaced && _mapPresents > 0 ? _lastPartyIssued : null,
        bars = _mapBars.Count(b => !b.IsNull), buttons = _mapButtons.ToDictionary(p => p.Key, p => DbAnim.CurrentAnimation(p.Value))
    };

    internal void RequireMap(int view)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view != _mapView || _partyOwner != _mapOwner || _partyScene.IsNull ||
            !SceneDb.Scenes.Valid(_mapScene) || !SceneDb.Scenes.Valid(_mapBoard) ||
            !SceneDb.Cameras.Valid(_mapCamera) || !SceneDb.Cameras.Valid(_mapEye) ||
            SceneDb.CamScene[_mapCamera.Index] != _mapScene || SceneDb.CamScene[_mapEye.Index] != _mapBoard ||
            !SceneDb.Objects.Valid(_mapFrame) || SceneDb.ObjScene[_mapFrame.Index] != _mapScene)
            throw new InvalidOperationException("Stale area map view.");
    }

    internal void OpenMap(int view, string frame, int columns, int rows, int pixels)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view < _mapView || (view == _mapView && _mapScene.IsNull))
            throw new InvalidOperationException("Stale area map view.");
        if (columns != _width || rows != _cells / _width || pixels is not (8 or 16 or 32) ||
            !frame.StartsWith("pnl_mapgen_", StringComparison.Ordinal) || frame.Length > 16 ||
            !GuiPass.Capturing || !SceneDb.Scenes.Valid(_partyScene))
            throw new InvalidDataException("Invalid area map input.");
        if (view == _mapView && pixels == _mapPixels &&
            frame.Equals(SceneDb.ObjModel[_mapFrame.Index]?.Name, StringComparison.OrdinalIgnoreCase))
        {
            RequireMap(view);
            return;
        }
        ReleaseMapPanel();
        try
        {
            _mapView = view;
            _mapOwner = _partyOwner;
            _mapAdmission = AlloyRenderer.FrameSeq;
            _mapPixels = pixels;
            (_mapScene, _mapCamera) = MapScene(frame);
            (_mapBoard, _mapEye) = MapScene("minimap");
            _mapFrame = PartyControl(frame, _mapScene);
            TintMap(_mapFrame, .5f);
            Add("ctl_map_pinsrc", "pinbutton");
            Add("ctl_map_zoomin", "upbutton");
            Add("ctl_map_zoomout", "downbutton");
            Add("ctl_btn_x", "xbutton");
            RequireMap(view);
            PlaceMap(0, 0, 0, 0);
        }
        catch { ReleaseMapPanel(); throw; }

        void Add(string model, string hook)
        {
            DbId button = PartyControl(model, _mapScene, _mapFrame, hook);
            _mapButtons.Add(model, button);
            SetMapButton(model, "up");
        }
    }

    private static (DbId Scene, DbId Camera) MapScene(string name)
    {
        nint shell = CreateScene("sceneGUI_" + name);
        DbId scene = Facade.SceneId(shell);
        DbId camera = default;
        try
        {
            camera = CreateSceneCamera(shell, name, false);
            DbCamera.SetViewAngle(camera, 0);
            DbCamera.SetOrientation(camera, Quaternion.Identity);
            return (scene, camera);
        }
        catch
        {
            if (SceneDb.Cameras.Valid(camera)) DestroySceneCamera(camera);
            DestroyScene(scene);
            throw;
        }
    }

    private static void TintMap(DbId obj, float alpha)
    {
        nint shell = Facade.ObjectShell(obj);
        ObjectSlots.Shift(obj, shell, shell, Vector3.One, alpha, false, false, 0);
    }

    // Input controls consume the installed model's own panel-local bounds.
    // Only the camera placement is quantized to integer viewport pixels.
    internal Vector4 MapBounds(string model)
    {
        HitFeed.Sync();
        Vector3 lo = SceneDb.HitObjBMin[_mapFrame.Index], hi = SceneDb.HitObjBMax[_mapFrame.Index];
        Vector4 rect;
        if (model.Equals(SceneDb.ObjModel[_mapFrame.Index]!.Name, StringComparison.OrdinalIgnoreCase))
            rect = new(0, 0, (hi.X - lo.X) * 100, (hi.Y - lo.Y) * 100);
        else if (model is "viewport" or "verticalindicator" or "horizontalindicator")
        {
            Vector3 a = PanelHook(_mapFrame, "viewport0"), b = PanelHook(_mapFrame, "viewport1");
            float w = (b.X - a.X) * 100, h = (b.Y - a.Y) * 100;
            if (model == "viewport") rect = new((a.X - lo.X) * 100, (hi.Y - b.Y) * 100, w, h);
            else
            {
                Vector3 p = PanelHook(_mapFrame, model);
                float left = (p.X - lo.X) * 100, top = (hi.Y - p.Y) * 100;
                rect = model == "verticalindicator" ? new(left, top, 3, h) : new(left, top - 3, w, 3);
            }
        }
        else if (_mapButtons.TryGetValue(model, out DbId button))
        {
            Vector3 a = SceneDb.HitObjBMin[button.Index], b = SceneDb.HitObjBMax[button.Index];
            rect = new((a.X - lo.X) * 100, (hi.Y - b.Y) * 100, (b.X - a.X) * 100, (b.Y - a.Y) * 100);
        }
        else throw new InvalidOperationException($"Unknown area map control {model}.");
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"CX map control {model} has no bounds.");
        return rect;
    }

    internal void PlaceMap(int x, int y, int panX, int panY)
    {
        Vector4 box = MapBounds(SceneDb.ObjModel[_mapFrame.Index]!.Name), viewport = MapBounds("viewport");
        int width = (int)MathF.Round(box.Z), height = (int)MathF.Round(box.W);
        int w = (int)MathF.Round(viewport.Z), h = (int)MathF.Round(viewport.W);
        if (w < 1 || h < 1 || w > width || h > height || panX < 0 || panY < 0)
            throw new InvalidDataException("Invalid CX map viewport.");
        Vector3 origin = SceneDb.HitObjBMin[_mapFrame.Index];
        Position(_mapCamera, x, y, width, height, new(origin.X, origin.Y, 10));
        // Scroll is measured from the top left. Boards narrower than the
        // viewport are centred, matching the game's scroll container.
        int across = _width * _mapPixels, tall = _cells / _width * _mapPixels;
        float left = Math.Min(0, across - w) * .5f + panX;
        float bottom = tall - h - Math.Min(0, tall - h) * .5f - panY;
        Position(_mapEye, checked(x + (int)MathF.Round(viewport.X)), checked(y + height - (int)MathF.Round(viewport.Y) - h),
                 w, h, new(left * TextObjects.UnitPerPixel, bottom * TextObjects.UnitPerPixel, 10));

        static void Position(DbId camera, int x, int y, int width, int height, Vector3 eye)
        {
            DbCamera.SetViewPort(camera, x, y, width, height);
            DbCamera.SetPosition(camera, eye);
            DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
        }
    }

    private static void MapPose(DbId obj, Vector3 position, Quaternion rotation)
    {
        Facade.SetXform(obj, Facade.ObjectShell(obj), position, rotation);
        DbAnim.ComposeFor(obj);
    }

    private static void MapClip(DbId obj, string clip)
    {
        if (clip is not ("up" or "down" or "hilite" or "disabled"))
            throw new InvalidDataException($"Invalid map button clip {clip}.");
        SetScrollClip(obj, clip);
    }

    internal void SetMapButton(string model, string clip)
    {
        if (!_mapButtons.TryGetValue(model, out DbId button))
            throw new InvalidDataException($"Unknown map button {model}.");
        MapClip(button, clip);
    }

    internal unsafe void SetMapBar(int horizontal, float sizeTime, float thumbTime, int offset)
    {
        if ((uint)horizontal > 1 || !float.IsFinite(sizeTime) || !float.IsFinite(thumbTime) ||
            offset < -1 || sizeTime < 0 || thumbTime < 0)
            throw new InvalidDataException("Invalid map panbar parameters.");
        ref DbId bar = ref _mapBars[horizontal];
        if (offset == -1)
        {
            if (!bar.IsNull) DestroyModelObject(bar);
            bar = default;
            return;
        }
        if (bar.IsNull) bar = PartyControl("ctl_map_panbar", _mapScene, _mapFrame,
                                           horizontal == 1 ? "horizontalindicator" : "verticalindicator");
        try
        {
            SetScrollClip(bar, "size", sizeTime);
            SetScrollClip(bar, "thumbsize", thumbTime);
            // The horizontal indicator's own attachment supplies its quarter
            // turn. Slot 41 takes the same local displacement on both axes.
            nint shell = Facade.ObjectShell(bar);
            var local = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 41);
            Vector3 at = -Vector3.UnitY * (offset * TextObjects.UnitPerPixel);
            fixed (byte* thumb = "thumb\0"u8)
                if (local(shell, (nint)thumb, EVec.From(at), EQuat.Identity) == 0)
                    throw new InvalidOperationException("CX refused the map panbar thumb.");
            DbAnim.ComposeFor(bar);
        }
        catch
        {
            DestroyModelObject(bar);
            bar = default;
            throw;
        }
    }

    private Vector3 MapPoint(float x, float y, float z)
    {
        float step = _mapPixels * TextObjects.UnitPerPixel / TileBuild.TileSize;
        Vector3 p = new(x * step, y * step, z);
        if (!float.IsFinite(p.LengthSquared())) throw new InvalidDataException("Invalid map position.");
        return p;
    }

    internal void SetMapTile(int index, string texture, int orientation)
    {
        if ((uint)index >= (uint)_cells || (uint)orientation > 3)
            throw new InvalidDataException($"Invalid map tile {index} or orientation {orientation}.");
        if (texture.Length == 0)
        {
            if (_mapTiles.Remove(index, out DbId old)) DestroyModelObject(old);
            return;
        }
        int t = TileBuild.At(Scene, index % _width, index / _width);
        if (t < 0 || !SceneDb.Objects.Valid(SceneDb.TileObj[t]) || SceneDb.TileOrient[t] != orientation)
            throw new InvalidDataException($"Map cell {index} has no corresponding CX tile.");
        if (!_mapTiles.TryGetValue(index, out DbId tile))
        {
            string model = _mapPixels switch { 8 => "ctl_icon_minimap", 16 => "ctl_icon_areamap", 32 => "gui_icon_0x0l",
                _ => throw new InvalidOperationException("No active area map zoom.") };
            tile = PartyControl(model, _mapBoard);
            _mapTiles.Add(index, tile);
        }
        try
        {
            Vector3 p = SceneDb.TilePos[t];
            MapPose(tile, MapPoint(p.X, p.Y, 0), SceneDb.ObjRot[SceneDb.TileObj[t].Index]);
            TintMap(tile, .8f);
            if (ObjectTex.Replace(tile, "gui_replace01", texture, kind: TexKind.Plain) <= 0)
                throw new InvalidDataException($"CX refused map tile image {texture}.");
            if (!TexRegistry.ResrefOf(MapImage(tile)).Equals(texture, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Missing map tile binding {texture}.");
            if (!_mapPlayer.IsNull) DbScene.RenderLast(_mapBoard, _mapPlayer);
        }
        catch
        {
            _mapTiles.Remove(index);
            DestroyModelObject(tile);
            throw;
        }
    }

    internal void SetMapPin(int kind, long reference, float x, float y, string clip)
    {
        if ((uint)kind > 1 || reference is < 0 or > uint.MaxValue)
            throw new InvalidDataException("Invalid map pin identity.");
        var key = (kind, (uint)reference);
        if (clip.Length == 0)
        {
            if (_mapPins.Remove(key, out DbId old)) DestroyModelObject(old);
            return;
        }
        Vector3 point = MapPoint(x, y, .1f);
        if (!_mapPins.TryGetValue(key, out DbId pin))
        {
            pin = PartyControl("ctl_map_pin", _mapBoard);
            _mapPins.Add(key, pin);
        }
        try
        {
            MapClip(pin, clip);
            MapPose(pin, point, Quaternion.Identity);
            if (!_mapPlayer.IsNull) DbScene.RenderLast(_mapBoard, _mapPlayer);
        }
        catch
        {
            _mapPins.Remove(key);
            DestroyModelObject(pin);
            throw;
        }
    }

    internal void SetMapPlayer(float x, float y, float heading)
    {
        if (!float.IsFinite(heading)) throw new InvalidDataException("Invalid map facing.");
        Vector3 position = MapPoint(x, y, .2f);
        if (_mapPlayer.IsNull) _mapPlayer = PartyControl("ctl_map_xmarker", _mapBoard);
        MapPose(_mapPlayer, position, Quaternion.CreateFromAxisAngle(Vector3.UnitZ, heading * (MathF.PI / 180)));
    }

    private static TexId MapImage(DbId tile)
    {
        int i = tile.Index, first = SceneDb.ObjPartFirst[i];
        for (int p = first; p < first + SceneDb.ObjPartCount[i]; p++)
            if (SceneDb.PartTexId[p * 4] != 0) return new TexId((uint)SceneDb.PartTexId[p * 4]);
        throw new InvalidDataException("Map cell lost its texture override.");
    }

    internal string PickMap(int px, int py)
    {
        if (_mapScene.IsNull || _mapAdmission == AlloyRenderer.FrameSeq) return "";
        DbId hit = CastPanel(_mapBoard, _mapEye, px, py, out _, _mapPlayer);
        if (!hit.IsNull)
        {
            foreach (var (key, pin) in _mapPins)
                if (pin == hit) return $"{key.Kind}:{key.Id}";
            return "";
        }
        hit = CastPanel(_mapScene, _mapCamera, px, py, out _);
        if (hit.IsNull || hit == _mapFrame) return "";
        if (hit == _mapBars[0]) return "verticalindicator";
        if (hit == _mapBars[1]) return "horizontalindicator";
        return SceneDb.ObjModel[hit.Index]?.Name ?? "";
    }

    private const string PinDragIcon = "ir_buy";
    private DbId _pinDragScene, _pinDragCamera, _pinDragImage;
    private bool _pinDragRequested;
    private int _pinDragPresents;

    internal void MoveMapDrag(int x, int y, int width, int height)
    {
        if (width == 0 && height == 0) { ReleaseMapDrag(); return; }
        if (_mapPresents == 0 || _notePlaced || _pinDragRequested || width <= 0 || height <= 0 ||
            (uint)x >= width || (uint)y >= height)
            throw new InvalidOperationException("Invalid or unpresented map pin drag.");
        try
        {
            if (_pinDragScene.IsNull)
            {
                (_pinDragScene, _pinDragCamera) = MapScene("MouseOverlay");
                SetDragIcon(_pinDragScene, ref _pinDragImage, PinDragIcon);
            }
            PositionDragCamera(_pinDragCamera, x, y, width, height);
        }
        catch { ReleaseMapDrag(); throw; }
    }

    private void RequestMapDrag()
    {
        if (_pinDragScene.IsNull) return;
        if (!_mapButtons.TryGetValue("ctl_map_pinsrc", out var button) || !SceneDb.Objects.Valid(button) ||
            SceneDb.ObjScene[button.Index] != _mapScene || SceneDb.ObjAttachTo[button.Index] != _mapFrame ||
            !SceneDb.Scenes.Valid(_pinDragScene) || !SceneDb.Cameras.Valid(_pinDragCamera) ||
            SceneDb.CamScene[_pinDragCamera.Index] != _pinDragScene || !SceneDb.Objects.Valid(_pinDragImage) ||
            SceneDb.ObjScene[_pinDragImage.Index] != _pinDragScene || _pinDragRequested)
            throw new InvalidOperationException("Detached CX map pin drag.");
        RequestDragView(_pinDragScene, _pinDragCamera);
        _pinDragRequested = true;
    }

    private void MapDragPresented()
    {
        if (_pinDragScene.IsNull) return;
        if (!_pinDragRequested) throw new InvalidOperationException("Missing CX map pin drag view.");
        _pinDragRequested = false;
        CheckSheetImage(_pinDragImage, "icon", PinDragIcon, requireRecipe: true);
        ++_pinDragPresents;
    }

    private object? MapDragStats()
    {
        if (_pinDragScene.IsNull) return null;
        int part = SheetPart(_pinDragImage, "icon");
        Vector3 eye = DbCamera.PosOf(_pinDragCamera);
        return new
        {
            scene = _pinDragScene.Value, camera = _pinDragCamera.Value, sceneName = SceneDb.SceneName[_pinDragScene.Index],
            front = _pinDragPresents > 0, presents = _pinDragPresents,
            x = (int)MathF.Round(-eye.X / TextObjects.UnitPerPixel),
            y = (int)MathF.Round(SceneDb.CamViewH[_pinDragCamera.Index] + eye.Y / TextObjects.UnitPerPixel),
            image = _pinDragImage.Value, model = SceneDb.ObjModel[_pinDragImage.Index]?.Name,
            icon = SheetImage(part), recipe = SceneDb.PartRecipe[part]
        };
    }

    private void ReleaseMapDrag()
    {
        if (SceneDb.Objects.Valid(_pinDragImage)) DestroyModelObject(_pinDragImage);
        if (SceneDb.Cameras.Valid(_pinDragCamera)) DestroySceneCamera(_pinDragCamera);
        if (SceneDb.Scenes.Valid(_pinDragScene)) DestroyScene(_pinDragScene);
        _pinDragScene = _pinDragCamera = _pinDragImage = default;
        _pinDragRequested = false;
        _pinDragPresents = 0;
    }

    internal void RequestMapView()
    {
        if (_mapScene.IsNull) return;
        RequireMap(_mapView);
        foreach (DbId tile in _mapTiles.Values)
        {
            TexId id = MapImage(tile);
            TexRegistry.ExpectKind(id, TexKind.Plain);
            if (!TexRegistry.Resident(id))
                throw new InvalidDataException($"Missing map tile texture {TexRegistry.ResrefOf(id)}.");
        }
        RequestGuiView(_mapScene, _mapCamera);
        if (_mapTiles.Count > 0 || _mapPins.Count > 0 || !_mapPlayer.IsNull)
            RequestGuiView(_mapBoard, _mapEye);
        RequestMapDrag();
    }

    internal void ReleaseMapPanel()
    {
        ReleaseMapDrag();
        ReleaseMapNote();
        _mapPresents = 0;
        if (!_mapPlayer.IsNull) DestroyModelObject(_mapPlayer);
        foreach (DbId pin in _mapPins.Values) DestroyModelObject(pin);
        foreach (DbId tile in _mapTiles.Values) DestroyModelObject(tile);
        foreach (DbId bar in _mapBars) if (!bar.IsNull) DestroyModelObject(bar);
        foreach (DbId button in _mapButtons.Values) DestroyModelObject(button);
        if (!_mapFrame.IsNull) DestroyModelObject(_mapFrame);
        _mapPins.Clear();
        _mapTiles.Clear();
        Array.Clear(_mapBars);
        _mapButtons.Clear();
        if (!_mapEye.IsNull) DestroySceneCamera(_mapEye);
        if (!_mapCamera.IsNull) DestroySceneCamera(_mapCamera);
        if (!_mapBoard.IsNull) DestroyScene(_mapBoard);
        if (!_mapScene.IsNull) DestroyScene(_mapScene);
        _mapPlayer = _mapFrame = _mapEye = _mapCamera = _mapBoard = _mapScene = default;
        _mapOwner = -1;
        _mapPixels = 0;
    }

    // The installed control and icon models against the two-cell gameplay
    // fixture. The TTR01 SET's first ImageMap2D is a real catalog TGA.
    private void CheckMapPanel(VkBackend vk, ExtenderLog log)
    {
        const string frame = "pnl_mapgen_4x2", image = "mitr01_a01";
        int view = _mapView + 1;
        int controls = DbGui.LastIssued;
        try
        {
            foreach (int pixels in new[] { 8, 16, 32 })
            {
                OpenMap(view, frame, 2, 1, pixels);
                RequireMap(view);
                DbId panel = _mapScene, board = _mapBoard, eye = _mapEye, camera = _mapCamera;
                var frameModel = SceneDb.ObjModel[_mapFrame.Index]!;
                Vector4 size = MapBounds(frame), viewport = MapBounds("viewport"), up = MapBounds("ctl_map_zoomin");
                if (MathF.Abs(viewport.Z - 64) > .01f || MathF.Abs(viewport.W - 32) > .01f ||
                    MapBounds("verticalindicator").Z != 3 || MapBounds("horizontalindicator").W != 3)
                    throw new InvalidDataException($"Invalid installed map viewport {viewport}.");
                PlaceMap(60, 80, 0, 0);
                SetMapButton("ctl_map_zoomin", pixels == 32 ? "disabled" : "hilite");
                SetMapButton("ctl_map_zoomout", pixels == 8 ? "disabled" : "up");
                SetMapBar(0, 29f / 30, 13f / 30, 4);
                SetMapBar(1, 61f / 30, 29f / 30, 8);
                if (Vector3.Distance(PanelHook(_mapBars[0], "thumb"), PanelHook(_mapFrame, "verticalindicator")
                        - Vector3.UnitY * .04f) > .0001f ||
                    Vector3.Distance(PanelHook(_mapBars[1], "thumb"), PanelHook(_mapFrame, "horizontalindicator")
                        + Vector3.UnitX * .08f) > .0001f)
                    throw new InvalidDataException("CX did not attach both map panbar thumbs to the panel.");
                SetMapTile(0, image, 0);
                SetMapTile(1, image, 0);
                SetMapPin(1, 42, 5, 5, "up");
                SetMapPlayer(5, 5, 90);
                DbId tile = _mapTiles[0], pin = _mapPins[(1, 42u)], arrow = _mapPlayer;
                var tileModel = SceneDb.ObjModel[tile.Index]!;
                TexId texture = MapImage(tile);
                Draw();
                long full = Draw();
                int ux = 60 + (int)(up.X + up.Z / 2), uy = 80 + (int)(size.W - up.Y - up.W / 2);
                int px = (int)SceneDb.CamViewX[eye.Index] + 32 - pixels / 2;
                int py = (int)SceneDb.CamViewY[eye.Index] + 16;
                string zoomHit = PickMap(ux, uy), pinHit = PickMap(px, py);
                log.Info($"CX map {pixels}px panel={panel.Value} board={board.Value} viewport={viewport} " +
                         $"draws={full} boardIssued={DbGui.LastIssued} zoom={zoomHit} pin={pinHit}.");
                if (zoomHit != "ctl_map_zoomin" || pinHit != "1:42" || PickMap(59, 80) != "" ||
                    DbGui.LastIssued != 4 || MapImage(_mapTiles[1]) != texture ||
                    !TexRegistry.Resident(texture) || TexRegistry.ResrefOf(texture) != image ||
                    _mapBars.Any(bar => DbAnim.RunCount(bar) != 2))
                    throw new InvalidDataException("CX map controls, disclosure or pin pick failed.");
                SetMapPin(1, 42, 5, 5, "down");
                if (DbAnim.CurrentAnimation(pin) != "down") throw new InvalidDataException("Map pin playback failed.");
                SetMapPin(1, 42, 5, 5, "");
                SetMapTile(0, "", 0);
                SetMapBar(0, 0, 0, -1);
                SetMapBar(1, 0, 0, -1);
                long reduced = Draw();
                if (SceneDb.Objects.Valid(pin) || SceneDb.Objects.Valid(tile) || PickMap(px, py) != "" ||
                    DbGui.LastIssued != 2 || reduced >= full || !TexRegistry.Resident(texture))
                    throw new InvalidDataException("A removed map control remained active.");
                bool rejected = false;
                try { SetMapTile(_cells, image, 0); }
                catch (InvalidDataException) { rejected = true; }
                if (!rejected || _mapTiles.Count != 1) throw new InvalidDataException("Map accepted a foreign tile.");
                ReleaseMapPanel();
                if (SceneDb.Scenes.Valid(panel) || SceneDb.Scenes.Valid(board) || SceneDb.Cameras.Valid(camera) ||
                    SceneDb.Cameras.Valid(eye) || SceneDb.Objects.Valid(arrow) || ModelCache.RefsOf(frameModel) != 0 ||
                    ModelCache.RefsOf(tileModel) != 0 || TexRegistry.StateOf(texture) is not (TexState.Idle or TexState.Free))
                    throw new InvalidDataException("CX retained a map scene, camera, model or tile image.");
                rejected = false;
                try { RequireMap(view); }
                catch (InvalidOperationException) { rejected = true; }
                if (!rejected) throw new InvalidOperationException("Stale area map owner accepted.");
                ++view;
            }
            if (Draw() != controls || DbGui.LastIssued != controls)
                throw new InvalidDataException("The player panel did not survive area map retirement.");
            log.Info("CX area map verified. Three zooms, clipped board, button and pin hits, disclosure and retirement.");
        }
        finally { ReleaseMapPanel(); }

        long Draw()
        {
            var start = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var end = GuiTotals();
            if (end.Submits != start.Submits + 1 || end.Draws <= start.Draws || !GuiPass.Capturing ||
                vk.HostFrameHeld || vk.Presents != 0 || vk.Faults != 0 || AlloyGate.Failed)
                throw new InvalidOperationException($"CX area map submission failed. {GuiPassVk.Stats()}");
            return end.Draws - start.Draws;
        }
    }
}
