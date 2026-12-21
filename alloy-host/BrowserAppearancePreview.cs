using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreAppearanceBegin(int view, int revision)
    {
        try { RequireBrowser(view).BeginAppearancePreview(revision); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreAppearancePiece(int view, int revision, byte* model, byte* anchor, double scale,
        int follow, byte* bitmap, int isPlt, byte* envmap, int parent, int graft, int* rows, int count)
    {
        try
        {
            if (rows == null || count != PltColors.Layers)
                throw new InvalidDataException("Expected ten appearance palette rows.");
            RequireBrowser(view).AddAppearancePiece(revision, Text(model), Text(anchor), (float)scale,
                InputBit(follow), Text(bitmap), InputBit(isPlt), Text(envmap), parent, InputBit(graft),
                new ReadOnlySpan<int>(rows, count));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreAppearancePose(int view, int revision, double yaw, double pitch, double zoom, byte* animation)
    {
        try
        {
            RequireBrowser(view).PoseAppearancePreview(revision, (float)yaw, (float)pitch, (float)zoom, Text(animation));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        // CGuiCGModelViewer has its own perspective camera on the screen. It
        // does not own a NUI texture, world creature, or player callbacks.
        private DbId _viewerScene, _viewerCamera;
        private Body? _viewerBody;
        private int _viewerRevision, _viewerPresents, _viewerIssued;
        private float _viewerYaw, _viewerPitch, _viewerZoom;
        private string _viewerClip = "";
        private System.Drawing.Rectangle _viewerRect;

        private nint ViewerShell()
        {
            if (!SceneDb.Scenes.Valid(_viewerScene) || SceneDb.SceneIsWorld[_viewerScene.Index] ||
                !SceneDb.Cameras.Valid(_viewerCamera) || SceneDb.CamScene[_viewerCamera.Index] != _viewerScene)
                throw new InvalidOperationException("Stale appearance viewport.");
            nint shell = SceneDb.SceneFacade[_viewerScene.Index];
            if (shell == 0 || Facade.SceneId(shell) != _viewerScene)
                throw new InvalidOperationException("Unbound appearance scene.");
            return shell;
        }

        internal void BeginAppearancePreview(int revision)
        {
            RequireActive();
            if (!IsAppearance || revision <= _viewerRevision || _requested)
                throw new InvalidOperationException("Stale appearance preview admission.");
            _viewerRevision = revision;
            RetireViewerBody();
            if (_viewerScene.IsNull)
            {
                (_viewerScene, _viewerCamera) = MapScene(NuiModelDoll.ViewName);
                // Stock CG_APPEARANCE setup, 0x1408ebb57..0x1408ebba3.
                DbCamera.SetPosition(_viewerCamera, new(0, 0, 10));
                DbCamera.SetClipDist(_viewerCamera, 8.5f, 100);
            }
            _ = ViewerShell();
            _viewerBody = new Body();
        }

        private Body RequireViewer(int revision)
        {
            RequireActive();
            if (!IsAppearance || revision != _viewerRevision || _requested || _viewerBody == null)
                throw new InvalidOperationException("Stale appearance model.");
            return _viewerBody;
        }

        internal void AddAppearancePiece(int revision, string model, string anchor, float scale,
            bool follow, string bitmap, bool isPlt, string envmap, int parent, bool graft, ReadOnlySpan<int> rows)
        {
            Body body = RequireViewer(revision);
            if (body.Posed) throw new InvalidOperationException("The appearance model is already sealed.");
            try
            {
                AppendPiece(body, View, _viewerScene, ViewerShell(), model, anchor, scale, follow,
                    bitmap, isPlt, envmap, parent, graft);
                SetDyeRows(body.Pieces[^1], rows);
            }
            catch
            {
                RetireViewerBody();
                throw;
            }
        }

        internal void PoseAppearancePreview(int revision, float yaw, float pitch, float zoom, string clip)
        {
            Body body = RequireViewer(revision);
            _ = ViewerShell();
            if (!SceneDb.Objects.Valid(body.Root) || SceneDb.ObjScene[body.Root.Index] != _viewerScene ||
                !float.IsFinite(yaw) || !float.IsFinite(pitch) || pitch is < -90 or > 0 ||
                !float.IsFinite(zoom) || zoom is < 0.4f or > 2.5f || body.Posed && _viewerClip != clip)
                throw new InvalidDataException("Invalid appearance pose or model.");
            if (body.Posed && _viewerYaw == yaw && _viewerPitch == pitch && _viewerZoom == zoom) return;
            try
            {
                bool initial = !body.Posed;
                // CGuiCGModelViewer::Update (0x1409d2e13..0x1409d2ebb).
                // Tilt the pivot offset from setup (+0x9c) with pitch only.
                var tilt = BehaviorMath.YawPitchRoll(0, pitch, 0);
                var turn = BehaviorMath.YawPitchRoll(yaw, 0, 0);
                var position = BehaviorMath.Rotate(tilt, new Vector3(0, 0, -1));
                PoseBody(body, position, BehaviorMath.Mul(tilt, turn));
                if (initial && clip.Length != 0)
                    PlayAnimation(body.Root, clip, 1, RunFlags.NoFadeIn, 0);
                // Preserve the client's wheel input without moving through
                // the stock near plane. At normal zoom the angle is 13°.
                DbCamera.SetViewAngle(_viewerCamera, 13f * zoom);
                (_viewerYaw, _viewerPitch, _viewerZoom, _viewerClip) = (yaw, pitch, zoom, clip);
            }
            catch
            {
                RetireViewerBody();
                throw;
            }
        }

        private unsafe void RequestAppearancePreview()
        {
            if (_viewerBody == null) return;
            if (!_viewerBody.Posed || !SceneDb.Objects.Valid(_viewerBody.Root) ||
                SceneDb.ObjScene[_viewerBody.Root.Index] != _viewerScene)
                throw new InvalidOperationException("Incomplete appearance model.");
            nint scene = ViewerShell();
            // Use the just-submitted parent rect. Perspective cameras do not
            // receive the ortho GUI model transform in WindowInputs.PanelRect.
            var frame = RenderSnapshot.Building;
            ref readonly var parent = ref frame.Views[frame.ViewCount - 1];
            if (parent.Scene != _scene || parent.Camera != _camera)
                throw new InvalidOperationException("Missing appearance panel view.");
            SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
            GuiUpscale.Ask(_camera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
            float scale = up.Valid ? up.Scale : 1f;
            Vector4 box = AppearanceViewer;
            if (box.Z <= 0 || box.W <= 0) throw new InvalidDataException("Empty appearance viewport.");
            DbCamera.SetViewPort(_viewerCamera,
                parent.X + BehaviorMath.Round(box.X * scale),
                parent.Y + BehaviorMath.Round((_extent.W - box.Y - box.W) * scale),
                BehaviorSolvers.ViewportSpan(0, box.Z * scale * TextObjects.UnitPerPixel),
                BehaviorSolvers.ViewportSpan(0, box.W * scale * TextObjects.UnitPerPixel));
            ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(scene, FrameDelta.Delta(0));
            RequestGuiView(_viewerScene, _viewerCamera, perspective: true);
            ref readonly var view = ref frame.Views[frame.ViewCount - 1];
            _viewerRect = new(view.X, view.Y, view.W, view.H);
        }

        private void PresentedAppearancePreview(bool covered)
        {
            if (_viewerBody == null) return;
            _viewerIssued = covered ? 0 : DbGui.LastIssued;
            ++_viewerPresents;
        }

        private void RetireViewerBody()
        {
            Body? body = _viewerBody;
            _viewerBody = null;
            _viewerPresents = _viewerIssued = 0;
            _viewerRect = default;
            _viewerClip = "";
            if (body != null) FreePieces(body);
        }

        private void ReleaseAppearancePreview()
        {
            try { RetireViewerBody(); }
            finally
            {
                if (!_viewerCamera.IsNull) DestroySceneCamera(_viewerCamera);
                if (!_viewerScene.IsNull) DestroyScene(_viewerScene);
                _viewerCamera = _viewerScene = default;
            }
        }

        private object? AppearancePreviewStats
        {
            get
            {
                if (_viewerBody is not { Posed: true } body) return null;
                _ = ViewerShell();
                int skinned = 0, palettes = 0;
                foreach (DbId obj in body.Pieces)
                {
                    if (!SceneDb.Objects.Valid(obj)) throw new InvalidOperationException("Stale appearance piece.");
                    int first = SceneDb.ObjPartFirst[obj.Index];
                    for (int p = first; p < first + SceneDb.ObjPartCount[obj.Index]; ++p)
                    {
                        int recipe = SceneDb.PartRecipe[p];
                        if (!SceneDb.PartEnabled[p] || SceneDb.PartMerged[p] || recipe < 0 ||
                            (DrawRecipe.Flags(recipe) & RecipeFlag.Skinned) == 0) continue;
                        ++skinned;
                        if (SceneDb.PartBoneBase[p] >= 0) ++palettes;
                    }
                }
                return new
                {
                    revision = _viewerRevision, scene = _viewerScene.Value, camera = _viewerCamera.Value,
                    modelView = SceneDb.SceneName[_viewerScene.Index], root = body.Root.Value,
                    models = body.Pieces.Select(p => SceneDb.ObjModel[p.Index]?.Name).ToArray(),
                    pieces = body.Pieces.Select(p => p.Value).ToArray(), rows = BodyPaletteRows(body),
                    clip = DbAnim.CurrentAnimation(body.Root), yaw = _viewerYaw, pitch = _viewerPitch,
                    zoom = _viewerZoom, angle = DbCamera.ViewAngleOf(_viewerCamera),
                    viewport = new[] { _viewerRect.X, _viewerRect.Y, _viewerRect.Width, _viewerRect.Height },
                    skinned, palettes, presents = _viewerPresents, issued = _viewerIssued
                };
            }
        }
    }
}
