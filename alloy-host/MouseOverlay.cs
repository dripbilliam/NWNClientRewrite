using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea.MouseOverlay? _pointer;

    // Same signed catalog owner as loading. A stale area must not move or
    // dismiss the next menu's cursor, even on the same device.
    [UnmanagedCallersOnly]
    public static int SoftwarePointer(int owner, byte* resource, int centered, int x, int y, int width, int height)
    {
        try
        {
            if (owner < 0 || _preLoadingView > 0) RequireLoadingSource(owner);
            else RequirePregame(owner);
            string name = Text(resource);
            if (name.Length == 0) { ReleasePointer(); return 0; }
            if (name.Length > 16 || !name.StartsWith("gui_mp_", StringComparison.Ordinal) ||
                name.AsSpan().IndexOfAny('.', '/', '\\') >= 0 ||
                width < 1 || height < 1 || (uint)x >= width || (uint)y >= height)
                throw new InvalidDataException("Invalid CX software pointer input.");
            bool center = InputBit(centered);
            _pointer ??= new LiveArea.MouseOverlay(_resources!);
            _pointer.Place(owner, name, center, x, y, width, height);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    internal static void RequestPointer(LiveArea? world = null)
    {
#if NWNANALOG_STANDALONE
        // Software mode itself holds the OS cursor. Only the HUD-specific
        // verdict suppresses the live model. Loading and menus own their view.
        if (_pointer != null && world != null && _interact?.Active is { MouseTargetBound: true } owner)
        {
            if (_area != world || owner.Generation != world.Generation)
                throw new InvalidOperationException("Stale CX cursor view.");
            if (MouseHudInput.Hidden(owner.Generation, owner.View, owner.Player)) return;
        }
#endif
        _pointer?.Request();
    }

    private static void ReleasePointer()
    {
        var pointer = _pointer;
        _pointer = null;
        pointer?.Dispose();
    }
}

internal sealed partial class LiveArea
{
    // CX partitions these views after NUI and popups, retaining their order
    // within MouseOverlay. Leave the final panel's DbGui receipt intact.
    internal void RequestMouseViews()
    {
        if (!_partyScene.IsNull && _partyImage.Length != 0)
        {
            if (_sheetPlaced) RequestSheetDrag();
            if (!_mapScene.IsNull) RequestMapDrag();
            if (_storePlaced && !_storeDragScene.IsNull) RequestDragView(_storeDragScene, _storeDragCamera);
            if (_barterPlaced && !_barterDragScene.IsNull) RequestDragView(_barterDragScene, _barterDragCamera);
        }
        LiveClient.RequestPointer(this);
    }

    internal sealed class MouseOverlay : IDisposable
    {
        private readonly SessionCatalog _catalog;
        private int _owner;
        private DbId _scene, _camera, _mouse;
        private string _icon = "", _clip = "";
        private int _part = -1, _index = -1, _submitted;
        private readonly bool _inspect = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1";
        private long _before, _submits;

        internal MouseOverlay(SessionCatalog catalog)
        {
            _catalog = catalog;
            try
            {
                (_scene, _camera) = MapScene("MouseOverlay");
                _mouse = PartyControl("gui_mouse", _scene);
            }
            catch { Dispose(); throw; }
        }

        internal void Place(int owner, string icon, bool center, int x, int y, int width, int height)
        {
            // Main and Options have distinct view ids on the same catalog.
            // SoftwarePointer has already rejected requests from retired pages.
            if (!ReferenceEquals(TexRegistry.SessionSource, _catalog) || !SceneDb.Objects.Valid(_mouse) ||
                SceneDb.ObjScene[_mouse.Index] != _scene)
                throw new InvalidOperationException("Detached CX software pointer.");
            _owner = owner;
            if (_icon != icon)
            {
                if (ObjectTex.Replace(_mouse, null, icon, kind: TexKind.Plain) != 1)
                    throw new InvalidDataException($"CX refused the cursor image {icon}.");
                _part = SheetPart(_mouse, "plane");
                _icon = icon;
                _index = -1;
            }
            string clip = center ? "center" : "default";
            if (_clip != clip)
            {
                MemberPose(_mouse, clip, 1f);
                DbAnim.ComposeFor(_mouse);
                _clip = clip;
                _index = -1;
            }
            PositionDragCamera(_camera, x, y, width, height);
        }

        internal void Request()
        {
            CheckSheetImage(_mouse, "plane", _icon, requireRecipe: false);
            if (_inspect)
            {
                _before = CaptureDraws();
                _submits = GuiTotals().Submits;
            }
            _index = RenderSnapshot.Building.ViewCount;
            RequestDragView(_scene, _camera);
            ++_submitted;
        }

        // GuiCapture resets its live cursors after Vulkan submission. Bound the
        // reused draw array to exactly this frame's records. A panel that
        // follows the pointer owns LastIssued, not the mouse view.
        private static long CaptureDraws()
        {
            var stats = GuiCapture.Stats();
            var draws = stats.AsSpan(stats.IndexOf(',') + 2);
            return long.Parse(draws[..draws.IndexOf(' ')]);
        }
        internal object? Evidence()
        {
            if (!_inspect || _index < 0) return null;
            int count = checked((int)(CaptureDraws() - _before)), issued = 0;
            if (GuiTotals().Submits > _submits && TexRegistry.TryResident(SceneDb.PartTex(_part, 0), out uint name, out _))
                foreach (ref readonly var draw in GuiCapture.Draws.AsSpan(0, count))
                    if (draw.Tex == (int)name && draw.Count > 0) ++issued;
            var eye = DbCamera.PosOf(_camera);
            return new
            {
                owner = _owner, scene = _scene.Value, sceneName = SceneDb.SceneName[_scene.Index],
                model = SceneDb.ObjModel[_mouse.Index]?.Name, image = _mouse.Value,
                clip = DbAnim.CurrentAnimation(_mouse), icon = SheetImage(_part),
                recipe = SceneDb.PartRecipe[_part], view = _index, issued, submissions = _submitted,
                x = (int)MathF.Round(-eye.X / TextObjects.UnitPerPixel),
                y = (int)MathF.Round(SceneDb.CamViewH[_camera.Index] + eye.Y / TextObjects.UnitPerPixel)
            };
        }

        public void Dispose()
        {
            if (SceneDb.Objects.Valid(_mouse)) DestroyModelObject(_mouse);
            if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera);
            if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene);
            _mouse = _camera = _scene = default;
        }
    }
}
