using System.Numerics;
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

    internal static NuiModelView.IViewport? OpenNuiCreatureViewport(ChatConnection chat, uint id, int width, int height)
    {
        int count = chat.NuiCreatureCount(id);
        if (count == 0) return null;
        if (count < 0) throw new InvalidDataException("Invalid NUI creature piece count.");
        return new ServerNuiViewport(NuiModelSource(width, height), default, width, height,
            creature: (chat, id, count));
    }

    internal static ReadOnlySpan<DbId> NuiCreaturePieces(NuiModelView.IViewport viewport) =>
        viewport is ServerNuiViewport native ? native.CreaturePieces : default;

    private sealed class ServerNuiViewport : NuiModelView.IViewport
    {
        private readonly IResourceSource _source;
        private readonly DbId _scene, _camera, _model, _head;
        private readonly Body? _body;
        private bool _disposed;

        internal ServerNuiViewport(IResourceSource source, DbId model, int width, int height,
            ReadOnlySpan<string> pieces = default, ReadOnlySpan<int> rows = default, bool layered = false,
            (ChatConnection Chat, uint Id, int Count)? creature = null)
        {
            _source = source;
            _model = model;
            try
            {
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                if (creature is { } actor)
                {
                    _body = new Body();
                    _head = AddCreature(_body, actor.Chat, actor.Id, actor.Count);
                    _model = _body.Root;
                }
                else if (pieces.IsEmpty)
                {
                    SceneDb.ObjFlags[_model.Index] |= ObjFlag.Gui;
                    ObjectSlots.JoinScene(_model, Facade.ObjectShell(_model), _scene, SceneDb.SceneFacade[_scene.Index]);
                    DbAnim.ComposeFor(_model);
                }
                else
                {
                    // Use the dropped-item assembly and its ownership order. Both
                    // secondary model pieces attach to the first one's root.
                    _body = new Body { IsItem = true };
                    for (int i = 0; i < pieces.Length; i++)
                    {
                        AppendPiece(_body, _scene.Value, _scene, SceneDb.SceneFacade[_scene.Index],
                            pieces[i], "", 1f, false, "", false, "", i == 0 ? -1 : 0, false);
                        DbId piece = _body.Pieces[i];
                        SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
                        if (layered && source.StorageKind(pieces[i], 6) != 0) ItemPaletteSlots(piece, pieces[i]);
                        if (!rows.IsEmpty) SetDyeRows(piece, rows);
                        DbAnim.ComposeFor(piece);
                    }
                    _model = _body.Root;
                }
                DbCamera.SetViewPort(_camera, 0, 0, width, height);
                RequireLive();
            }
            catch { Dispose(); throw; }
        }

        private DbId AddCreature(Body body, ChatConnection chat, uint id, int count)
        {
            DbId head = default;
            // The live appearance owns the piece order, attachment indices and palettes.
            // Only this viewport owns the newly admitted objects.
            void Write(string model, string anchor, float scale, bool follow, string bitmap, bool isPlt,
                string envmap, int parentIndex, bool graft, string itemPalette, ReadOnlySpan<int> rows, int scope, int equipmentSlot)
            {
                AppendPiece(body, id, _scene, SceneDb.SceneFacade[_scene.Index], model, anchor, scale, follow,
                    bitmap, isPlt, envmap, parentIndex, graft);
                DbId piece = body.Pieces[^1];
                SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
                if (itemPalette.Length != 0) ItemPaletteSlots(piece, itemPalette);
                if (!rows.IsEmpty) SetDyeRows(piece, rows);
                // The same selector also names a compound weapon's middle piece.
                if (equipmentSlot == 0 && scope == 254)
                {
                    if (!head.IsNull) throw new InvalidDataException("Duplicate NUI creature head.");
                    head = piece;
                }
            }

            for (int i = 0; i < count; ++i)
            {
                chat.NuiCreaturePiece(id, i, Write);
                if (body.Pieces.Count != i + 1)
                    throw new InvalidDataException("Incomplete NUI creature appearance.");
            }
            PoseBody(body, Vector3.Zero, Quaternion.Identity);
            return head;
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
                return _body is { IsItem: true } body
                    ? System.Runtime.InteropServices.CollectionsMarshal.AsSpan(body.Pieces) : default;
            }
        }

        public ReadOnlySpan<DbId> CreaturePieces
        {
            get
            {
                RequireLive();
                return _body is { IsItem: false } body
                    ? System.Runtime.InteropServices.CollectionsMarshal.AsSpan(body.Pieces) : default;
            }
        }

        public nint Head
        {
            get
            {
                RequireLive();
                if (_head.IsNull) return 0;
                if (!SceneDb.Objects.Valid(_head) || Facade.ObjectId(Facade.ObjectShell(_head)) != _head)
                    throw new InvalidOperationException("Stale NUI creature head.");
                return Facade.ObjectShell(_head);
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
                if (_body != null) FreePieces(_body);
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
