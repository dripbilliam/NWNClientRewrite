using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The named model is a GUI scene member, independent of the world object
    // registry. NuiModelView owns its slot, target, framing and camera pose.
    internal static unsafe NuiModelView.IViewport? OpenNuiViewport(string resref, int width, int height)
    {
        if (string.IsNullOrEmpty(resref) || !NuiModelTarget.ValidResRef(resref)) return null;
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(width);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(height);
        if (LiveClient.NewAurObject == null || TexRegistry.SessionSource is not { } source ||
            !ReferenceEquals(source, ModelCache.Source))
            throw new InvalidOperationException("Missing CX NUI model factory or catalog.");

        byte[] key = System.Text.Encoding.UTF8.GetBytes(resref + "\0");
        nint shell;
        fixed (byte* name = key) shell = LiveClient.NewAurObject((nint)name, 0, 0);
        if (shell == 0) return null;
        DbId model = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(model)) throw new InvalidOperationException("Invalid CX NUI model shell.");
        // CX can return an object with no model or a failed part tree. Never
        // admit that object as the target of a server image.
        if (SceneDb.ObjModel[model.Index] == null || SceneDb.ObjPartCount[model.Index] == 0)
        {
            DestroyModelObject(model);
            return null;
        }
        return new ServerNuiViewport(source, model, width, height);
    }

    private sealed class ServerNuiViewport : NuiModelView.IViewport
    {
        private readonly IResourceSource _source;
        private readonly DbId _scene, _camera, _model;
        private bool _disposed;

        internal ServerNuiViewport(IResourceSource source, DbId model, int width, int height)
        {
            _source = source;
            _model = model;
            try
            {
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                SceneDb.ObjFlags[_model.Index] |= ObjFlag.Gui;
                ObjectSlots.JoinScene(_model, Facade.ObjectShell(_model), _scene, SceneDb.SceneFacade[_scene.Index]);
                DbAnim.ComposeFor(_model);
                DbCamera.SetViewPort(_camera, 0, 0, width, height);
                RequireLive();
            }
            catch { Dispose(); throw; }
        }

        private void RequireLive()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (!ReferenceEquals(_source, TexRegistry.SessionSource) || !ReferenceEquals(_source, ModelCache.Source) ||
                !SceneDb.Scenes.Valid(_scene) || SceneDb.SceneIsWorld[_scene.Index] ||
                !SceneDb.Cameras.Valid(_camera) || SceneDb.CamScene[_camera.Index] != _scene ||
                !SceneDb.Objects.Valid(_model) || SceneDb.ObjScene[_model.Index] != _scene ||
                Facade.SceneId(SceneDb.SceneFacade[_scene.Index]) != _scene ||
                Facade.CameraId(SceneDb.CamFacade[_camera.Index]) != _camera ||
                Facade.ObjectId(Facade.ObjectShell(_model)) != _model)
                throw new InvalidOperationException("Stale CX NUI viewport.");
        }

        public nint Scene { get { RequireLive(); return SceneDb.SceneFacade[_scene.Index]; } }
        public nint Camera { get { RequireLive(); return SceneDb.CamFacade[_camera.Index]; } }
        public nint Model { get { RequireLive(); return Facade.ObjectShell(_model); } }

        public unsafe void Submit()
        {
            ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(Scene, FrameDelta.Delta(0));
            RequestGuiView(_scene, _camera, perspective: true);
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            try { if (SceneDb.Objects.Valid(_model)) DestroyModelObject(_model); }
            finally
            {
                try { if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera); }
                finally { if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene); }
            }
        }
    }
}
