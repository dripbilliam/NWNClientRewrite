using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe IResourceSource NuiModelSource(int width, int height)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(width);
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(height);
        if (LiveClient.NewAurObject == null || TexRegistry.SessionSource is not { } source ||
            !ReferenceEquals(source, ModelCache.Source))
            throw new InvalidOperationException("Missing CX NUI model factory or catalog.");

        return source;
    }

    // Model images are GUI scene members, independent of world object identity.
    // NuiModelView owns their slot, framing and camera pose.
    internal static unsafe NuiModelView.IViewport? OpenNuiViewport(string resref, int width, int height)
    {
        var source = NuiModelSource(width, height);
        nint shell = NuiModelTarget.NewModel(resref, (NewAurObjectFn)LiveClient.NewAurObject);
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

    internal static NuiModelView.IViewport? OpenNuiItemViewport(ReadOnlySpan<string> names,
        ReadOnlySpan<int> rows, bool layered, int width, int height)
    {
        if (names.IsEmpty) return null;
        if (names.Length is not (1 or 3) || (!rows.IsEmpty && rows.Length != PltColors.Layers))
            throw new InvalidDataException("Invalid NUI item parts or palette.");
        return new ServerNuiViewport(NuiModelSource(width, height), default, width, height, names, rows, layered);
    }

    private sealed class ServerNuiViewport : NuiModelView.IViewport
    {
        private readonly IResourceSource _source;
        private readonly DbId _scene, _camera, _model;
        private readonly Body? _item;
        private bool _disposed;

        internal ServerNuiViewport(IResourceSource source, DbId model, int width, int height,
            ReadOnlySpan<string> pieces = default, ReadOnlySpan<int> rows = default, bool layered = false)
        {
            _source = source;
            _model = model;
            try
            {
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                if (pieces.IsEmpty)
                {
                    SceneDb.ObjFlags[_model.Index] |= ObjFlag.Gui;
                    ObjectSlots.JoinScene(_model, Facade.ObjectShell(_model), _scene, SceneDb.SceneFacade[_scene.Index]);
                    DbAnim.ComposeFor(_model);
                }
                else
                {
                    // Use the dropped-item assembly and its ownership order. Both
                    // secondary model pieces attach to the first one's root.
                    _item = new Body { IsItem = true };
                    for (int i = 0; i < pieces.Length; i++)
                    {
                        AppendPiece(_item, _scene.Value, _scene, SceneDb.SceneFacade[_scene.Index],
                            pieces[i], "", 1f, false, "", false, "", i == 0 ? -1 : 0, false);
                        DbId piece = _item.Pieces[i];
                        SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
                        if (layered && source.StorageKind(pieces[i], 6) != 0) ItemPaletteSlots(piece, pieces[i]);
                        if (!rows.IsEmpty) SetDyeRows(piece, rows);
                        DbAnim.ComposeFor(piece);
                    }
                    _model = _item.Root;
                }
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

        public ReadOnlySpan<DbId> ItemPieces
        {
            get
            {
                RequireLive();
                return _item == null ? default : System.Runtime.InteropServices.CollectionsMarshal.AsSpan(_item.Pieces);
            }
        }

        public unsafe void Submit()
        {
            ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(Scene, FrameDelta.Delta(0));
            RequestGuiView(_scene, _camera, perspective: true);
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            try
            {
                if (_item != null) FreePieces(_item);
                else if (SceneDb.Objects.Valid(_model)) DestroyModelObject(_model);
            }
            finally
            {
                try { if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera); }
                finally { if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene); }
            }
        }
    }
}
