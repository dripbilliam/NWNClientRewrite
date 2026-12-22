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
        DbId model = NewNuiModel(resref);
        return model.IsNull ? null : new ServerNuiViewport(source, model, width, height);
    }

    private static unsafe DbId NewNuiModel(string resref)
    {
        nint shell = NuiModelTarget.NewModel(resref, (NewAurObjectFn)LiveClient.NewAurObject);
        if (shell == 0) return default;
        DbId model = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(model)) throw new InvalidOperationException("Invalid CX NUI model shell.");
        // CX can return an object with no model or a failed part tree. Never
        // admit that object as the target of a server image.
        if (SceneDb.ObjModel[model.Index] == null || SceneDb.ObjPartCount[model.Index] == 0)
        {
            DestroyModelObject(model);
            return default;
        }
        return model;
    }

    internal static NuiModelView.IViewport? OpenNuiItemViewport(ReadOnlySpan<string> names,
        ReadOnlySpan<int> rows, bool layered, int width, int height)
    {
        if (names.IsEmpty) return null;
        if (names.Length is not (1 or 3) || (!rows.IsEmpty && rows.Length != PltColors.Layers))
            throw new InvalidDataException("Invalid NUI item parts or palette.");
        return new ServerNuiViewport(NuiModelSource(width, height), default, width, height, names, rows, layered);
    }

    internal static NuiModelView.IViewport? OpenNuiBlank(ChatConnection chat, int row, string model, int width, int height,
        NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet,
        NuiModelGear.Dressing? armor) =>
        right == null && left == null && helmet == null && armor == null
            ? OpenNuiViewport(model, width, height)
            : OpenNuiCreatureViewport(chat, null, width, height, row, right, left, helmet, armor, model);

    private static NuiModelView.IViewport? OpenNuiCreatureViewport(ChatConnection chat, Body? owner, int width, int height,
        int appearance, NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet,
        NuiModelGear.Dressing? armor, string? rowModel = null)
    {
        if ((owner == null) != (rowModel != null)) throw new ArgumentException("Missing or ambiguous NUI preview source.");
        uint? id = owner?.ActorId;
        nint dressed = 0;
        try
        {
            int count = id.HasValue && armor == null ? chat.NuiCreatureCount(id.Value) : chat.NuiArmor(id, appearance, armor, out dressed);
            if (count == 0) return null;
            if (count < 0 || ((owner == null || armor != null) && dressed == 0))
                throw new InvalidDataException("Invalid NUI creature piece source.");
            return new ServerNuiViewport(NuiModelSource(width, height), default, width, height,
                creature: (chat, owner, count, appearance, dressed, rowModel), right: right, left: left, helmet: helmet);
        }
        finally
        {
            if (dressed != 0) chat.ReleaseNuiArmor(dressed);
        }
    }

    internal static ReadOnlySpan<DbId> NuiCreaturePieces(NuiModelView.IViewport viewport) =>
        viewport is ServerNuiViewport native ? native.CreaturePieces : default;

    private sealed class ServerNuiViewport : NuiModelView.IViewport
    {
        private readonly IResourceSource _source;
        private readonly DbId _scene, _camera, _model, _head;
        private readonly Body? _body, _owner;
        private readonly InventoryAppearance? _previewHelmet;
        private bool _equippedHelmet;
        private bool _textureProgram;
        private readonly List<(DbId Piece, string Bitmap, bool IsPlt, string ItemPalette)> _primary = [];
        private List<DbId>? _materialRiders;
        private byte[] _bodyValues = [], _helmetValues = [];
        private readonly Dictionary<int, DbId> _lights = new();
        private readonly List<(ushort Row, int Scope, DbId Rider, NuiModelVfx.SourceLight Input)> _listedLights = [];
        private readonly List<DbId> _effects = [];
        private readonly List<(DbId Rider, NuiModelPhaseOwner Timer)> _modelPhases = [];
        private readonly Dictionary<DbId, NuiCurveOwner> _curves = new();
        private readonly List<NuiAudioOwner> _sounds = new();
        private readonly List<NuiPulseOwner> _pulses = [];
        private Vector4? _unshifted;
        private bool _highlighted;
        private Vector3? _unlit;
        private float? _effectAlpha;
        private bool _frozen;
        private bool _disposed;

        internal ServerNuiViewport(IResourceSource source, DbId model, int width, int height,
            ReadOnlySpan<string> pieces = default, ReadOnlySpan<int> rows = default, bool layered = false,
            (ChatConnection Chat, Body? Owner, int Count, int Appearance, nint Dressed, string? RowModel)? creature = null,
            NuiItemIcons.WearModel? right = null, NuiItemIcons.WearModel? left = null, NuiItemIcons.WearModel? helmet = null)
        {
            _source = source;
            _model = model;
            try
            {
                (_scene, _camera) = MapScene(NuiModelDoll.ViewName);
                if (creature is { } actor)
                {
                    _body = new Body();
                    _owner = actor.Owner;
                    _previewHelmet = helmet?.Owner as InventoryAppearance;
                    _head = AddCreature(_body, actor.Chat, actor.Owner?.ActorId, actor.Count, actor.Appearance, actor.Dressed, right, left, helmet, actor.RowModel);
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

        private DbId AddCreature(Body body, ChatConnection chat, uint? id, int count, int appearance, nint dressed,
            NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet, string? rowModel)
        {
            // A row-only preview has a private scene and no world actor.
            long owner = id.HasValue ? id.Value : _scene.Value;
            DbId head = default;
            var main = right == null ? default : chat.NuiHand(id, appearance, NuiModelGear.RightHand,
                right.BaseItem, right.Models, right.Colors);
            var off = left == null || main.OccupiesBoth ? default : chat.NuiHand(id, appearance, NuiModelGear.LeftHand,
                left.BaseItem, left.Models, left.Colors);
            var helm = helmet == null ? default : chat.NuiHand(id, appearance, NuiModelGear.HeadSlot,
                helmet.BaseItem, helmet.Models, helmet.Colors);
            // CX selected the overrides. Keep the indices of unaffected parts
            // valid even if the displaced equipment used several models.
            int[]? indices = dressed == 0 && right == null && left == null && helmet == null ? null : new int[count];
            int source = 0, robe = -1;
            // The live appearance owns the piece order, attachment indices and palettes.
            // Only this viewport owns the newly admitted objects.
            void Write(string model, string anchor, float scale, bool follow, string bitmap, bool isPlt,
                string envmap, int parentIndex, bool graft, string itemPalette, ReadOnlySpan<int> rows, int scope, int equipmentSlot, bool optionalAnchor, bool primary)
            {
                if (source == 0 && rowModel != null && !string.Equals(model, rowModel, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("NUI dressing changed the appearance root.");
                if (indices != null)
                {
                    // A live helmet or bare modular head already occupies this anchor.
                    if (helmet != null && equipmentSlot == 0 && anchor == helm.Anchor ||
                        equipmentSlot == NuiModelGear.RightHand && right != null ||
                        equipmentSlot == NuiModelGear.LeftHand && (left != null || main.OccupiesBoth))
                    {
                        indices[source] = -1;
                        return;
                    }
                    if (parentIndex >= 0)
                    {
                        if (parentIndex >= source || indices[parentIndex] < 0)
                            throw new InvalidDataException("Invalid NUI equipment parent.");
                        parentIndex = indices[parentIndex];
                    }
                    if (dressed != 0 && optionalAnchor)
                    {
                        // Redressing can expose a wing or tail that had no live parent.
                        // Resolve on this copy's CX root and grafts. The robe is a separate rider.
                        int at = ObjectSlots.PartByName(body.Root, anchor);
                        if (at >= 0)
                            parentIndex = body.Pieces.IndexOf(SceneDb.PartObj[at]);
                        else if (robe >= 0)
                            parentIndex = robe;
                    }
                    indices[source] = body.Pieces.Count;
                    if (equipmentSlot == 0 && scope == 18) robe = indices[source];
                }
                if (!AppendPiece(body, owner, _scene, SceneDb.SceneFacade[_scene.Index], model, anchor, scale, follow,
                        bitmap, isPlt, envmap, parentIndex, graft, dressed != 0 && optionalAnchor))
                {
                    // The optional tail or wing's parent can lose its socket when redressed.
                    indices![source] = -1;
                    return;
                }
                DbId piece = body.Pieces[^1];
                SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
                if (itemPalette.Length != 0) ItemPaletteSlots(piece, itemPalette);
                if (primary) _primary.Add((piece, bitmap, isPlt, itemPalette));
                if (!rows.IsEmpty) SetDyeRows(piece, rows);
                // The bare head and an equipped helmet use different visual
                // selectors. A weapon may reuse either selector on another anchor.
                if (equipmentSlot == 0 && anchor == "head_g" && scope is 254 or 255)
                {
                    if (!head.IsNull) throw new InvalidDataException("Duplicate NUI creature head.");
                    head = piece;
                    _equippedHelmet = scope == 255;
                }
                if (!graft && equipmentSlot == 0 && scope is 243 or 252 or 253 or 254)
                    (_materialRiders ??= []).Add(piece);
            }

            for (; source < count; ++source)
                chat.NuiCreaturePiece(id, dressed, source, Write);

            DbId Attach(NuiItemIcons.WearModel item,
                (string Anchor, float Scale, int[] Rows, bool Layered, bool OccupiesBoth) hand)
            {
                // CX's model-view contract places a hand item on the creature
                // root when that skeleton has no matching hand. A missing
                // helmet socket remains distinct. See ui-policy-contract.md.
                string anchor = hand.Anchor;
                if (DbAnim.PartByName(body.Root, anchor) < 0)
                {
                    if (ReferenceEquals(item, helmet)) return default;
                    anchor = "root";
                }
                int first = body.Pieces.Count;
                foreach (string model in item.Names)
                {
                    bool secondary = hand.OccupiesBoth && body.Pieces.Count > first;
                    AppendPiece(body, owner, _scene, SceneDb.SceneFacade[_scene.Index], model,
                        secondary ? "root" : anchor, hand.Scale, false, "", false, "",
                        secondary ? first : 0, false);
                    DbId piece = body.Pieces[^1];
                    SceneDb.ObjFlags[piece.Index] |= ObjFlag.Gui;
                    string palette = hand.Layered && _source.StorageKind(model, 6) != 0 ? model : "";
                    if (palette.Length != 0) ItemPaletteSlots(piece, palette);
                    _primary.Add((piece, "", false, palette));
                    if (hand.Rows.Length > 0) SetDyeRows(piece, hand.Rows);
                }
                return body.Pieces[first];
            }

            if (helmet != null) head = Attach(helmet, helm);
            if (right != null) Attach(right, main);
            if (left != null && !main.OccupiesBoth) Attach(left, off);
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

        // NuiModelVfx owns the list. These are the game-side operations on
        // the preview's real scene and never touch the world actor.
        public bool AddEffect(int appearance, ushort row, byte part, bool mute, NuiModelVfx.SourceEffect? source)
        {
            RequireLive();
            if (LiveClient.NuiAppearances() is not { } chat)
                throw new InvalidOperationException("No owner for the NUI effect.");
            int start = _effects.Count;
            bool complete = false, orient = false;
            NuiAudioOwner? sound = null;
            NuiPulseOwner? pulse = null;
            try
            {
                if (source is { Light: { } light } physical)
                {
                    if (_owner == null) throw new InvalidOperationException("Missing NUI light owner.");
                    var rider = StartLight(light);
                    if (rider.IsNull) return false;
                    if (!mute) sound = chat.NuiEffectAudio(row, SceneDb.ObjPos[_model.Index]);
                    LiveClient.NuiTrialProbe?.ObservedEffect(_model, row, false, source, rider);
                    _lights.Add(physical.Id, rider);
                    if (_lights.Count == 1) _owner.LightState += OnLightState;
                    complete = true;
                    return true;
                }
                Span<int> priorLights = stackalloc int[2 * _listedLights.Count];
                Span<byte> attached = stackalloc byte[_listedLights.Count + 1];
                for (int i = 0; i < _listedLights.Count; i++)
                {
                    priorLights[2 * i] = _listedLights[i].Row;
                    priorLights[2 * i + 1] = _listedLights[i].Scope;
                }
                if (!chat.TryNuiEffect(appearance, row, part, mute, priorLights, attached, out var listed, out int scope,
                    out string root, out string impact, out string head, out string texture, out float? alpha,
                    out Vector3? tint, out bool highlight, out bool freeze, out orient, out pulse)) return false;
                if (listed.HasValue && source != null) return false;
                if (!Mount(root, "root") || !Mount(impact, "impact") || !Mount(head, "head")) return false;
                if (texture.Length != 0)
                {
                    var area = LiveClient.FrameArea ?? throw new InvalidOperationException("NUI effect outside a live area.");
                    _textureProgram = true;
                    if (_primary.Count == 0) area.ReplaceActorTexture(_model, texture);
                    else foreach (var target in _primary) area.ReplaceActorTexture(target.Piece, texture);
                }
                DbId listedRider = default;
                if (listed is { } input)
                {
                    listedRider = StartLight(input);
                    if (listedRider.IsNull) return false;
                }
                if (freeze && !_frozen) SetFrozen(true);
                if (alpha.HasValue || tint.HasValue) PublishColor(tint, alpha, highlight);
                if (!mute) sound = chat.NuiEffectAudio(row, SceneDb.ObjPos[_model.Index]);
                if (listed is { } admitted)
                {
                    // The game selected this doll's own effects in CX admission order.
                    // Apply earlier attachment changes only after the new rider loaded.
                    for (int i = 0; i < _listedLights.Count; i++)
                    {
                        var item = _listedLights[i];
                        SyncLight(item.Rider, item.Input, attached[i] != 0);
                    }
                    _listedLights.Add((row, scope, listedRider, admitted));
                    LiveClient.NuiTrialProbe?.ObservedListedLight(_model, row, listedRider);
                }
                LiveClient.NuiTrialProbe?.ObservedEffect(_model, row, alpha.HasValue || tint.HasValue, source,
                    _effects.Count > start ? _effects[start] : default);
                complete = true;
                return true;
            }
            finally
            {
                if (!complete)
                {
                    try { sound?.Dispose(); }
                    finally
                    {
                        try { pulse?.Dispose(); }
                        finally { RemoveEffects(start); }
                    }
                }
                else
                {
                    if (sound != null) _sounds.Add(sound);
                    if (pulse != null) _pulses.Add(pulse);
                }
            }

            DbId StartLight(NuiModelVfx.SourceLight program)
            {
                var rider = Create(program.Model);
                if (rider.IsNull) return default;
                SyncLight(rider, program, program.Attached);
                PlayAnimation(rider, program.Clip, program.Speed, 3, 0);
                return rider;
            }

            unsafe DbId Create(string resource)
            {
                DbId effect = NewNuiModel(resource);
                if (effect.IsNull) return default;
                _effects.Add(effect);
                SceneDb.ObjFlags[effect.Index] |= ObjFlag.Gui;
                if (source is { Count: 1, FirstScope: 0 } input)
                {
                    if (input.Declared.Length != VisualXform.Size)
                        throw new InvalidDataException("Invalid NUI effect transform.");
                    nint shell = Facade.ObjectShell(effect);
                    var curves = chat.NuiEffectCurves(input.Id);
                    try { VisualXform.BindPreview(shell, curves.Sample); }
                    catch { curves.Dispose(); throw; }
                    _curves.Add(effect, curves);
                    fixed (byte* data = input.Declared)
                        ((delegate* unmanaged<nint, nint, void>)GobSlot(shell, 28))(shell, (nint)data);
                    curves.RequireValid();
                }
                return effect;
            }

            bool Mount(string resource, string anchor)
            {
                if (resource.Length == 0) return true;
                int at = ObjectSlots.PartByName(_model, anchor);
                if (at < 0) return false;
                DbId effect = Create(resource);
                if (effect.IsNull) return false;
                ObjectSlots.AttachAt(effect, Facade.ObjectShell(effect), _model, at, ObjectSlots.Mode(orient ? 0 : 3));
                if (SceneDb.ObjScene[effect.Index] != _scene || SceneDb.ObjAttachTo[effect.Index] != _model)
                    throw new InvalidOperationException("Unattached NUI effect.");
                bool played = PlayEffectClip(effect, "impact\0"u8, 1, out float length);
                var timer = chat.NuiModelPhase(played, length, out bool duration);
                if (timer != null) _modelPhases.Add((effect, timer));
                if (duration) PlayEffectClip(effect, "duration\0"u8, 0, out _);
                return true;
            }
        }

        // The Aurora slot applies this rider's animation-speed transform.
        // A missing optional clip is a normal result for an effect model.
        private unsafe bool PlayEffectClip(DbId rider, ReadOnlySpan<byte> name, int flags, out float length)
        {
            if (!SceneDb.Objects.Valid(rider) || SceneDb.ObjAttachTo[rider.Index] != _model ||
                SceneDb.ObjScene[rider.Index] != _scene)
                throw new InvalidOperationException("Retired NUI effect animation target.");
            var gob = new CX.Engine.Gob(Facade.ObjectShell(rider));
            bool played;
            fixed (byte* text = name) played = gob.PlayAnimation((nint)text, 1, flags, 0) != 0;
            string clip = System.Text.Encoding.UTF8.GetString(name[..^1]);
            DbAnim.GetAnimation(rider, clip, out _, out length);
            LiveClient.NuiTrialProbe?.ObservedModelClip(_model, rider, clip, played, length);
            return played;
        }

        private void OnLightState(int id, NuiModelVfx.SourceLight light)
        {
            if (!_lights.TryGetValue(id, out var rider)) return;
            SyncLight(rider, light, light.Attached);
        }

        private void SyncLight(DbId rider, NuiModelVfx.SourceLight light, bool attached) =>
            SyncViewLight(rider, _model, _scene, light.Anchor, light.Head, new(0, light.Forward, light.Up), attached);

        // A freeze gates only the creature's own animation owners, never
        // the scene, the attached effects, or the actor being previewed.
        private unsafe void SetFrozen(bool frozen)
        {
            var pieces = CreaturePieces;
            if (pieces.IsEmpty) throw new InvalidOperationException("Missing NUI animation owner.");
            foreach (var piece in pieces)
            {
                nint shell = Facade.ObjectShell(piece);
                if (!SceneDb.Objects.Valid(piece) || Facade.ObjectId(shell) != piece)
                    throw new InvalidOperationException("Retired NUI animation owner.");
                ((delegate* unmanaged<nint, void>)GobSlot(shell, frozen ? 60 : 59))(shell);
            }
            _frozen = frozen;
        }

        // The game's animation-base color slot supplies the same RGB to
        // illumination and tint. Its opacity is independent of the fade
        // CX applies to the doll when it orbits the model.
        private void PublishColor(Vector3? tint, float? alpha, bool highlight)
        {
            Vector4 prior = SceneDb.ObjTint[_model.Index];
            _unshifted ??= prior;
            if (alpha.HasValue) _effectAlpha = alpha;
            if (tint is { } rgb)
            {
                _unlit ??= SceneDb.ObjEmissive[_model.Index];
                Illuminate(rgb);
                if (highlight)
                {
                    DbScene.AddHighlight(_scene, _model, rgb);
                    _highlighted = true;
                }
            }
            Shift(tint ?? new Vector3(prior.X, prior.Y, prior.Z), _effectAlpha ?? prior.W);
        }

        private void Illuminate(Vector3 rgb)
        {
            nint shell = Facade.ObjectShell(_model);
            ObjectSlots.Shift(_model, shell, shell, rgb, 0f, true, true, 0);
        }

        private void Shift(Vector3 tint, float alpha)
        {
            nint shell = Facade.ObjectShell(_model);
            ObjectSlots.Shift(_model, shell, shell, tint, alpha, false, true, 0);
        }

        private void RemoveEffects(int start)
        {
            while (_effects.Count > start)
            {
                var model = _effects[^1];
                if (_modelPhases.Count > 0 && _modelPhases[^1].Rider == model)
                {
                    _modelPhases[^1].Timer.Dispose();
                    _modelPhases.RemoveAt(_modelPhases.Count - 1);
                }
                if (_curves.Remove(model, out var curves))
                {
                    try { VisualXform.ReleasePreview(Facade.ObjectShell(model), curves.Sample); }
                    finally { curves.Dispose(); }
                }
                DestroyModelObject(model);
                _effects.RemoveAt(_effects.Count - 1);
            }
        }

        public void ClearEffects()
        {
            if (_lights.Count != 0)
            {
                _owner!.LightState -= OnLightState;
                _lights.Clear();
            }
            // CX kills the preview effects as one set. An unrelated one-shot
            // or a voice belonging to the live creature stays with its owner.
            Exception? releaseError = null;
            void Release(IDisposable owner)
            {
                try { owner.Dispose(); }
                catch (Exception error) { releaseError ??= error; }
            }
            foreach (var sound in _sounds) Release(sound);
            _sounds.Clear();
            foreach (var pulse in _pulses) Release(pulse);
            _pulses.Clear();
            _listedLights.Clear();
            RemoveEffects(0);
            if (releaseError != null) throw new InvalidOperationException("NUI effect release failed.", releaseError);
            if (_curves.Count != 0 || _modelPhases.Count != 0)
                throw new InvalidOperationException("Retired NUI preview retained effect curves or model phases.");
            // CX retires the previous list as a unit and wears any remaining
            // effects again. Only this doll owns these appearance inputs.
            if (_textureProgram)
            {
                if (_primary.Count == 0) RestoreProgramTexture(_model, "", false);
                else foreach (var target in _primary)
                {
                    RestoreProgramTexture(target.Piece, target.Bitmap, target.IsPlt);
                    if (target.ItemPalette.Length != 0) ItemPaletteSlots(target.Piece, target.ItemPalette);
                }
                _textureProgram = false;
            }
            if (_frozen) SetFrozen(false);
            _effectAlpha = null;
            if (_unlit is { } emission)
            {
                Illuminate(emission);
                _unlit = null;
            }
            if (_highlighted)
            {
                DbScene.RemoveHighlight(_scene, _model);
                _highlighted = false;
            }
            LiveClient.NuiTrialProbe?.EffectsCleared(_model);
            if (_unshifted is not { } original) return;
            Shift(new(original.X, original.Y, original.Z), original.W);
            _unshifted = null;
        }

        public unsafe void Submit()
        {
            if (_owner != null || _previewHelmet != null)
            {
                var chat = LiveClient.NuiAppearances() ?? throw new InvalidOperationException("Retired preview material owner.");
                if (_owner != null)
                {
                    chat.NuiValues(_owner.ActorId, 0, _model, _materialRiders, ref _bodyValues);
                    if (_equippedHelmet) chat.NuiValues(_owner.ActorId, 1, _head, null, ref _helmetValues);
                }
                // A literal @look has no item owner. A known-item override
                // follows only the original admission that supplied the copy.
                if (!_head.IsNull && _previewHelmet is { } item &&
                    ReferenceEquals(item, LiveClient.NuiItemAppearance(item.ItemId)))
                    chat.NuiValues(item.ItemId, 2, _head, null, ref _helmetValues);
            }
            float delta = FrameDelta.Delta(0);
            foreach (var pulse in _pulses)
            {
                var color = pulse.Advance(delta, out float alpha);
                if (color is { } rgb)
                {
                    PublishColor(rgb, null, true);
                    LiveClient.NuiTrialProbe?.ObservedPreviewHighlight(_model);
                }
                else
                {
                    PublishColor(null, alpha, false);
                    LiveClient.NuiTrialProbe?.ObservedPulse(_model);
                }
                pulse.Published();
            }
            for (int i = 0; i < _modelPhases.Count;)
            {
                var phase = _modelPhases[i];
                if (!phase.Timer.Advance(delta)) { i++; continue; }
                _modelPhases.RemoveAt(i);
                using (phase.Timer) PlayEffectClip(phase.Rider, "duration\0"u8, 0, out _);
            }
            ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(Scene, delta);
            foreach (var curves in _curves.Values) curves.RequireValid();
            foreach (var sound in _sounds) sound.Move(SceneDb.ObjPos[_model.Index]);
            RequestGuiView(_scene, _camera, perspective: true);
        }

        public void Dispose()
        {
            if (_disposed) return;
            try { ClearEffects(); }
            finally
            {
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
}
