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
        return new ModelViewport(source, model, width, height, factory);
#else
        return new ServerNuiViewport(source, model, width, height);
#endif
    }

    internal static unsafe NuiModelView.IViewport? OpenNuiItemViewport(ReadOnlySpan<string> names,
        ReadOnlySpan<int> rows, bool layered, int width, int height, NewAurObjectFn factory)
    {
        if (names.IsEmpty) return null;
        if (names.Length is not (1 or 3) || (!rows.IsEmpty && rows.Length != PltColors.Layers))
            throw new InvalidDataException("Invalid NUI item parts or palette.");
        var source = NuiModelSource(width, height, factory);
#if NWNANALOG_STANDALONE
        return new ModelViewport(source, default, width, height, factory, names, rows, layered);
#else
        return new ServerNuiViewport(source, default, width, height, names, rows, layered);
#endif
    }

    // Use the dropped-item assembly and its ownership order. Both secondary
    // models are independent objects attached to the first one's root.
    private static unsafe void JoinNuiItem(Body body, DbId scene, IResourceSource source, NewAurObjectFn factory,
        ReadOnlySpan<string> pieces, ReadOnlySpan<int> rows, bool layered)
    {
        for (int i = 0; i < pieces.Length; i++)
        {
            AppendPiece(factory, body, scene.Value, scene, SceneDb.SceneFacade[scene.Index],
                pieces[i], "", 1f, false, "", false, "", i == 0 ? -1 : 0, false);
            DbId piece = body.Pieces[i];
            SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
            if (layered && source.StorageKind(pieces[i], 6) != 0) ItemPaletteSlots(piece, pieces[i]);
            if (!rows.IsEmpty) SetDyeRows(piece, rows);
            DbAnim.ComposeFor(piece);
        }
    }

    private static unsafe DbId AttachNuiGear(NewAurObjectFn factory, Body body, long owner, DbId scene,
        IResourceSource source, List<(DbId Piece, string Bitmap, bool IsPlt, string ItemPalette)>? primary,
        NuiItemIcons.WearModel item, (string Anchor, float Scale, int[] Rows, bool Layered, bool OccupiesBoth) hand,
        bool helmet = false)
    {
        // CX's model-view contract places a hand item on the creature
        // root when that skeleton has no matching hand. A missing
        // helmet socket remains distinct. See ui-policy-contract.md.
        string anchor = hand.Anchor;
        if (DbAnim.PartByName(body.Root, anchor) < 0)
        {
            if (helmet) return default;
            anchor = "root";
        }
        int first = body.Pieces.Count;
        foreach (string model in item.Names)
        {
            bool secondary = hand.OccupiesBoth && body.Pieces.Count > first;
            AppendPiece(factory, body, owner, scene, SceneDb.SceneFacade[scene.Index], model,
                secondary ? "root" : anchor, hand.Scale, false, "", false, "",
                secondary ? first : 0, false);
            DbId piece = body.Pieces[^1];
            SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
            string palette = hand.Layered && source.StorageKind(model, 6) != 0 ? model : "";
            if (palette.Length != 0) ItemPaletteSlots(piece, palette);
            primary?.Add((piece, "", false, palette));
            if (hand.Rows.Length > 0) SetDyeRows(piece, hand.Rows);
        }
        return body.Pieces[first];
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
    private sealed partial class ModelViewport : NuiModelView.IPieceViewport
    {
        private readonly IResourceSource _source;
        private readonly DbId _scene, _camera, _model;
        private bool _disposed;

        private readonly Body? _body;

        internal unsafe ModelViewport(IResourceSource source, DbId model, int width, int height,
            NewAurObjectFn factory, ReadOnlySpan<string> pieces = default, ReadOnlySpan<int> rows = default,
            bool layered = false)
        {
            _source = source;
            _model = model;
            try
            {
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                if (pieces.IsEmpty) JoinNamedNuiModel(_scene, _model);
                else
                {
                    _body = new Body { IsItem = true };
                    JoinNuiItem(_body, _scene, source, factory, pieces, rows, layered);
                    _model = _body.Root;
                }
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

        public ReadOnlySpan<DbId> ItemPieces
        {
            get
            {
                RequireLive();
                return _body == null ? default : System.Runtime.InteropServices.CollectionsMarshal.AsSpan(_body.Pieces);
            }
        }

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
                if (_body != null) FreePieces(_body);
                else if (SceneDb.Objects.Valid(_model)) ObjectSlots.DestroyRecord(_model);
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
