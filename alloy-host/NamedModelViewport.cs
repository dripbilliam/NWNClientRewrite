using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe IResourceSource NuiModelSource(int width, int height, NewAurObjectFn factory)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(width);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(height);
        if (factory == null || TexRegistry.SessionSource is not { } source ||
            !ReferenceEquals(source, ModelCache.Source))
            throw new InvalidOperationException("Missing CX NUI model factory or catalog.");
        return source;
    }

    // The session and the installed check both supply CX's registered model factory.
    // NuiModelView owns the image slot, framing and camera pose.
    internal static unsafe NuiModelView.IViewport? OpenNuiViewport(string resref, int width, int height,
        NewAurObjectFn factory)
    {
        var source = NuiModelSource(width, height, factory);
        DbId model = NewNuiModel(resref, factory);
        if (model.IsNull) return null;
#if NWNANALOG_STANDALONE
        return new NamedModelViewport(source, model, width, height);
#else
        return new ServerNuiViewport(source, model, width, height);
#endif
    }

    private static void JoinNamedNuiModel(DbId scene, DbId model)
    {
        SceneDb.ObjFlags[model.Index] |= ObjFlag.Gui;
        ObjectSlots.JoinScene(model, Facade.ObjectShell(model), scene, SceneDb.SceneFacade[scene.Index]);
        DbAnim.ComposeFor(model);
    }

    private static void RequireNuiViewport(IResourceSource source, DbId scene, DbId camera, DbId model)
    {
        if (!ReferenceEquals(source, TexRegistry.SessionSource) || !ReferenceEquals(source, ModelCache.Source) ||
            !SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index] ||
            !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene ||
            !SceneDb.Objects.Valid(model) || SceneDb.ObjScene[model.Index] != scene ||
            Facade.SceneId(SceneDb.SceneFacade[scene.Index]) != scene ||
            Facade.CameraId(SceneDb.CamFacade[camera.Index]) != camera ||
            Facade.ObjectId(Facade.ObjectShell(model)) != model)
            throw new InvalidOperationException("Stale CX NUI viewport.");
    }

#if NWNANALOG_STANDALONE
    private sealed class NamedModelViewport : NuiModelView.IViewport
    {
        private readonly IResourceSource _source;
        private readonly DbId _scene, _camera, _model;
        private bool _disposed;

        internal NamedModelViewport(IResourceSource source, DbId model, int width, int height)
        {
            _source = source;
            _model = model;
            try
            {
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                JoinNamedNuiModel(_scene, _model);
                DbCamera.SetViewPort(_camera, 0, 0, width, height);
                RequireLive();
            }
            catch { Dispose(); throw; }
        }

        private void RequireLive()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            RequireNuiViewport(_source, _scene, _camera, _model);
        }

        public nint Scene { get { RequireLive(); return SceneDb.SceneFacade[_scene.Index]; } }
        public nint Camera { get { RequireLive(); return SceneDb.CamFacade[_camera.Index]; } }
        public nint Model { get { RequireLive(); return Facade.ObjectShell(_model); } }

        public void Submit()
        {
            AnimateScene(Scene, FrameDelta.Delta(0));
            RequestGuiView(_scene, _camera, perspective: true);
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            try
            {
                if (SceneDb.Objects.Valid(_model)) ObjectSlots.DestroyRecord(_model);
            }
            finally
            {
                try { if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera); }
                finally { if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene); }
            }
        }
    }
#endif
}
