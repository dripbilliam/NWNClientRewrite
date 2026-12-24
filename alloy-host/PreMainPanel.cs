using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The main menu belongs to its own catalog and window view. No area,
    // controlled creature, or world camera exists at this point.
    internal sealed class PreMainPanel : IDisposable
    {
        private static readonly string[] MainTags =
        [
            "NewButton", "LoadButton", "MultiButton", "MoviesButton",
            "OptionsButton", "ExitButton", "RepoNewsButton"
        ];
        private static readonly string[] MultiplayerTags =
        [
            "NewButton", "LoadButton", "IntJoinButton", "LANJoinButton", "DirConnectButton", "CancelButton"
        ];
        // Like in-game Options, COptionsPanel removes Sound after importing the GUI.
        private static readonly string[] PreOptionsTags =
        [
            "GameButton", "VideoOptsButton", "ControlButton", "NWSyncButton",
            "CloseButton", "XButton", "TGuiLabel", "BuildNumber"
        ];
        private readonly SessionCatalog _catalog;
        private readonly string[] _tags;
        private readonly DbId[] _buttons, _labels;
        private readonly int[] _refs;
        private Vector3 _buildNumberAnchor;
        private DbId _scene, _camera, _panel;
        private Vector4 _extent;
        private int _enabled, _presents, _issued;
        private readonly Tooltip _hint = new();
        private Window? _hintWindow;
        private VertexBatch? _hintBatch;
        private int _hintVertices, _noticeVertices;
        private bool _placed, _requested, _disposed;

        internal int View { get; }
        internal bool Options { get; }
        internal bool Multiplayer { get; }
        private KeysPanel? _keys;
        private bool _keysRequested;
        internal KeysPanel Keys => _keys ??= new(_catalog, CutHint);
        private VideoPanel? _video;
        internal VideoPanel Video => _video ??= new(_catalog);
        private string Resource => Options ? "options_pregame" : Multiplayer ? "pre_multiplayer" : "pre_main";

        internal PreMainPanel(SessionCatalog catalog, int view, bool options = false, bool multiplayer = false)
        {
            ArgumentNullException.ThrowIfNull(catalog);
            if (options && multiplayer) throw new ArgumentException("Ambiguous pregame page.");
            if (view < 0 || !GuiPass.Capturing || !ReferenceEquals(TexRegistry.SessionSource, catalog))
                throw new InvalidOperationException("Missing CX main menu view, GUI pass or active pregame catalog.");
            _catalog = catalog;
            View = view;
            Options = options;
            Multiplayer = multiplayer;
            _tags = options ? PreOptionsTags : multiplayer ? MultiplayerTags : MainTags;
            _buttons = new DbId[options ? 6 : _tags.Length];
            _labels = new DbId[_tags.Length];
            _refs = new int[_tags.Length];
            Array.Fill(_refs, -1);
            try
            {
                Create();
                RequireActive();
                _hintWindow = new Window(0, 0, 0, 0)
                {
                    Focusable = false, HitTestOverride = static (_, _) => false, DrawOver = DrawHint
                };
            }
            catch { Dispose(); throw; }
        }

        private void Create()
        {
            byte[] data = _catalog.Read(Resource, 2047) ?? throw new InvalidDataException($"Missing {Resource}.gui.");
            if (Gff.TryParse(data, out string? why) is not { FileType: "GUI " } gui)
                throw new InvalidDataException($"Invalid {Resource}.gui: {why}");
            GffStruct root = gui.Top;
            string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
            if (root.Get("Obj_Type")?.Integer != 3 ||
                !model.Equals(Options ? "pnl_opt_gen" : "pnl_mainmenu", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Invalid {Resource} panel.");
            var children = JournalChildren(root);
            (_scene, _camera) = MapScene(model.ToUpperInvariant());
            _panel = PartyControl(model, _scene);
            for (int slot = 0; slot < _tags.Length; ++slot)
            {
                string tag = _tags[slot];
                bool button = slot < _buttons.Length, closeX = Options && slot == 5;
                if (!children.TryGetValue(tag, out var source) ||
                    source.Get("Obj_Type")?.Integer != (button ? closeX ? 1 : 9 : 5) ||
                    !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Missing {Resource} control {tag}.");
                DbId control = _panel;
                if (button)
                {
                    control = _buttons[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _scene);
                    int hook = JournalAnchor(_panel, JournalName(source, "Obj_Parent_Hook"));
                    ObjectSlots.AttachAt(control, Facade.ObjectShell(control), _panel, hook, SceneDb.AttachTranslate);
                    PvpOffset(control, source, "Obj_");
                    SetScrollClip(control, "up");
                    if (closeX) continue;
                }
                if (source.Get("Obj_Caption")?.Struct is not { } caption)
                    throw new InvalidDataException($"Missing {Resource} caption {tag}.");
                DbId text = _labels[slot] = TextObjects.Create(_scene, 1);
                if (Options)
                    ConfigureOptionsCaption(text, source, caption, control, button, false, slot == 7, ref _buildNumberAnchor);
                else
                    ConfigureDialogText(text, source, caption, control, false, false);
                long reference = caption.Get("Obj_StrRef")?.Integer ?? -1;
                int authored = reference is -1 or uint.MaxValue ? -1 : checked((int)reference);
                _refs[slot] = Options ? slot switch
                {
                    1 => 0x1baf, 2 => 0x28ad, 3 or 7 => -1,
                    _ => authored >= 0 ? authored : throw new InvalidDataException($"Missing {Resource} string ref {tag}.")
                } : authored;
                if (Options && slot == 3) SetStoreText(text, "Storage", false);
                // The retail News button stores its literal caption without a StrRef.
                if (!Options && authored < 0) SetStoreText(text, JournalName(caption, "AurString_Text"), false);
            }

            // PNL_MAINMENU bounds contain the logo only. Include the actual
            // control meshes beneath it in the GUI camera's viewport.
            HitFeed.Fold();
            Vector3 lo = SceneDb.HitObjBMin[_panel.Index], hi = SceneDb.HitObjBMax[_panel.Index];
            foreach (DbId button in _buttons)
            {
                lo = Vector3.Min(lo, SceneDb.HitObjBMin[button.Index]);
                hi = Vector3.Max(hi, SceneDb.HitObjBMax[button.Index]);
            }
            _extent = SheetBox(lo, hi);
            _extent.Z = MathF.Ceiling(_extent.Z);
            _extent.W = MathF.Ceiling(_extent.W);
        }

        private void RequireActive()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (!ReferenceEquals(TexRegistry.SessionSource, _catalog) || !GuiPass.Capturing ||
                !SceneDb.Scenes.Valid(_scene) || !SceneDb.Cameras.Valid(_camera) ||
                SceneDb.CamScene[_camera.Index] != _scene || !SceneDb.Objects.Valid(_panel) ||
                SceneDb.ObjScene[_panel.Index] != _scene)
                throw new InvalidOperationException("Stale CX pregame menu.");
            for (int slot = 0; slot < _tags.Length; ++slot)
            {
                DbId parent = _panel;
                if (slot < _buttons.Length)
                {
                    parent = _buttons[slot];
                    if (!SceneDb.Objects.Valid(parent) || SceneDb.ObjScene[parent.Index] != _scene ||
                        SceneDb.ObjAttachTo[parent.Index] != _panel)
                        throw new InvalidOperationException($"Detached {Resource} control {_tags[slot]}.");
                    if (Options && slot == 5) continue;
                }
                DbId text = _labels[slot];
                if (!SceneDb.Objects.Valid(text) || SceneDb.ObjScene[text.Index] != _scene ||
                    SceneDb.ObjAttachTo[text.Index] != parent)
                    throw new InvalidOperationException($"Detached {Resource} caption {_tags[slot]}.");
            }
        }

        internal int LabelRef(int slot)
        {
            RequireActive();
            if ((uint)slot >= _refs.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            return _refs[slot];
        }

        internal void Label(int slot, string caption)
        {
            RequireActive();
            if ((uint)slot >= _labels.Length || _labels[slot].IsNull || (Options && slot == 3) ||
                string.IsNullOrWhiteSpace(caption))
                throw new InvalidDataException($"Invalid {Resource} caption {slot}.");
            if (Options && slot >= 6) SetFreeOptionsCaption(_labels[slot], caption, slot == 7 ? _buildNumberAnchor : null);
            else SetStoreText(_labels[slot], caption, false);
        }

        internal void Place(int x, int y, int pressed, int hover, int enabledMask)
        {
            RequireActive();
            if (pressed < -1 || pressed >= _buttons.Length || hover < -1 || hover >= _buttons.Length ||
                enabledMask < 0 || enabledMask >= 1 << _buttons.Length)
                throw new InvalidDataException($"Invalid {Resource} button state.");
            for (int slot = 0; slot < _labels.Length; ++slot)
                if (!_labels[slot].IsNull && TextObjects.Of(_labels[slot]) is not { LineCount: > 0 })
                    throw new InvalidOperationException($"Missing {Resource} caption {_tags[slot]}.");
            int c = _camera.Index;
            if (!_placed || x != SceneDb.CamViewX[c] || y != SceneDb.CamViewY[c])
            {
                DbCamera.SetViewPort(_camera, x, y, (int)_extent.Z, (int)_extent.W);
                DbCamera.SetPosition(_camera, new(_extent.X * TextObjects.UnitPerPixel,
                    -(_extent.Y + _extent.W) * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[c]);
                _presents = _issued = 0;
            }
            for (int slot = 0; slot < _buttons.Length; ++slot)
            {
                bool enabled = (enabledMask & (1 << slot)) != 0;
                if (Options && slot == 5)
                {
                    SetScrollClip(_buttons[slot], enabled && pressed == slot ? "down" : "up");
                    continue;
                }
                SetScrollClip(_buttons[slot], !enabled ? "disabled" :
                    pressed == slot ? "down" : hover == slot ? "hilite" : "up");
                if (!_placed || ((_enabled ^ enabledMask) & (1 << slot)) != 0)
                {
                    float brightness = enabled ? 1f : .5f;
                    TextSlots.SetColorDefault(_labels[slot], brightness, brightness, brightness, 1);
                }
            }
            _enabled = enabledMask;
            if (!_placed) HitFeed.Fold();
            _placed = true;
        }

        internal Vector4 Bounds(int slot)
        {
            RequireActive();
            if (slot == _buttons.Length) return new(0, 0, _extent.Z, _extent.W);
            if ((uint)slot >= _buttons.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            HitFeed.Fold();
            int b = _buttons[slot].Index;
            Vector4 box = SheetBox(SceneDb.HitObjBMin[b], SceneDb.HitObjBMax[b]);
            box.X -= _extent.X;
            box.Y -= _extent.Y;
            return box;
        }

        internal int Pick(int x, int y)
        {
            RequireActive();
            if (!_placed || _presents == 0) return -1;
            DbId hit = CastPanel(_scene, _camera, x, y, out _);
            if (hit.IsNull) return -1;
            if (hit == _panel) return _buttons.Length;
            int slot = Array.IndexOf(_buttons, hit);
            if (slot >= 0) return slot;
            int caption = Array.IndexOf(_labels, hit);
            return caption >= _buttons.Length ? _buttons.Length : caption;
        }

        internal void CutHint() => _hint.Cut();

        internal void PointHint(int slot, int x, int y, string description)
        {
            if (Options && description.Length > 0 && _keys?.KeyRowIdentity(slot) is { } row)
                _hint.Hover(row, description, x, y, y);
            else if (!Options && (uint)slot < _buttons.Length && (_enabled & (1 << slot)) == 0 && description.Length > 0)
                _hint.Hover(_tags[slot], description, x, y, y);
            else _hint.Leave();
        }

        internal string StartupNotice { get; set; } = "";

        private void DrawHint()
        {
            _hintVertices = _noticeVertices = 0;
            bool active = Multiplayer ? !GameGate.AtMainMenu && !GameGate.InModule : GameGate.AtMainMenu;
            if ((!_requested && !_keysRequested) || !active || KnobPanelService.IsOpen)
            {
                _hint.Cut();
                return;
            }
            if (TextRig.Atlas is not { } face || !TextRig.Ready) return;
            var batch = _hintBatch ??= new VertexBatch(face.SolidU, face.SolidV);
            batch.Reset(face.SolidU, face.SolidV);
            // A missing button sound is nonfatal. The menu stays interactive.
            if (StartupNotice.Length > 0)
                UiText.Draw(batch, face, StartupNotice, 24, 24 + face.Ascent, PanelChrome.Tx,
                    Math.Max(1, TextRig.ViewportW - 48));
            int noticeVertices = batch.VertexCount;
            _hint.Draw(batch, face, face.Ascent, PanelChrome.C(PanelChrome.ListBg), PanelChrome.Tx,
                TextRig.ViewportW, TextRig.ViewportH);
            int vertices = batch.VertexCount;
            if (vertices == 0) return;
            var layer = UiHostService.Windows(UiLayer.Popup);
            int before = layer.VertN;
            TextRig.DrawBatch(batch.AsSpan(), vertices);
            // A startup message shares this batch, even during the tooltip dwell.
            if (layer.VertN - before != vertices * VertexBatch.Floats) return;
            _noticeVertices = noticeVertices;
            _hintVertices = vertices - noticeVertices;
        }

        internal void RequestKeys(int view)
        {
            RequireActive();
            if (!Options || _keys == null) throw new InvalidOperationException("Missing pregame Controls panel.");
            _keys.RequireKeys(view);
            _keys.RequestKeysView();
            _keysRequested = true;
        }

        internal void KeysPresented()
        {
            if (!_keysRequested) throw new InvalidOperationException("Unrequested pregame Controls panel.");
            _keysRequested = false;
            _keys!.KeysPresented(true);
        }

        internal void RequestVideo(int view)
        {
            RequireActive();
            if (!Options || _video == null) throw new InvalidOperationException("Missing pregame Video panel.");
            _video.RequireVideo(view);
            _video.RequestVideoView();
        }

        internal void RequestView()
        {
            RequireActive();
            if (!_placed) throw new InvalidOperationException($"Unplaced {Resource} view.");
            RequestGuiView(_scene, _camera);
            _requested = true;
        }

        internal void Presented(bool coveredByDialog = false)
        {
            RequireActive();
            if (!_requested || !coveredByDialog && (DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd')))
                throw new InvalidOperationException($"CX refused the {Resource} view. {DbGui.Stats()}");
            _requested = false;
            _issued = coveredByDialog ? 0 : DbGui.LastIssued;
            ++_presents;
        }

        // A detached model still draws. Check the catalog index after the first
        // PostPresent, when a delayed module unload used to drop the new menu.
        internal void VerifyFirstPresent(TextWriter log)
        {
            if (_presents != 1 || Options || Multiplayer ||
                Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") != "1") return;
            var models = new HashSet<ModelDef>();
            foreach (var id in _buttons.Prepend(_panel))
            {
                var model = SceneDb.ObjModel[id.Index];
                if (model == null || !ReferenceEquals(ModelCache.FindModel(model.Name), model) || ModelCache.RefsOf(model) <= 0)
                    throw new InvalidOperationException("CX lost a live menu model from the catalog after presentation.");
                models.Add(model);
            }
            var owners = TexRegistry.CountOwners();
            if (!ReferenceEquals(ModelCache.Source, _catalog) || owners.Textures == 0 || owners.References == 0)
                throw new InvalidOperationException("CX lost the active menu source or its indexed textures.");
            log.WriteLine($"Menu view {View} after PostPresent: {models.Count} indexed models, {owners.Textures} indexed textures, {owners.References} references.");
        }

        private int Recipe(DbId id) => _presents > 0 ? ResidentPanelRecipe(id) : -1;

        internal object Stats
        {
            get
            {
                RequireActive();
                return new
                {
                    view = View, options = Options, multiplayer = Multiplayer,
                    scene = _scene.Value, camera = _camera.Value, panel = _panel.Value,
                    model = SceneDb.ObjModel[_panel.Index]?.Name, recipe = Recipe(_panel),
                    x = SceneDb.CamViewX[_camera.Index], y = SceneDb.CamViewY[_camera.Index],
                    presents = _presents, issued = _issued, enabledMask = _enabled,
                    hint = _hint.Hovering, hintVertices = _hintVertices, noticeVertices = _noticeVertices,
                    keys = _keys?.KeysStats, video = _video?.VideoStats,
                    controls = _buttons.Select((button, slot) =>
                    {
                        DbId text = _labels[slot];
                        var doc = text.IsNull ? null : TextObjects.Of(text);
                        return new
                        {
                            slot, tag = _tags[slot], button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                            model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button),
                            enabled = (_enabled & (1 << slot)) != 0, recipe = Recipe(button),
                            labelRef = _refs[slot], text = text.Value, caption = doc == null ? "" : PanelTextString(EditSelect.Joined(doc)),
                            visibleCaption = doc == null ? "" : CompassCaption(doc),
                            vertices = doc?.QuadVerts ?? 0
                        };
                    }).ToArray(),
                    labels = Enumerable.Range(0, _labels.Length).Where(slot => !_labels[slot].IsNull).Select(slot =>
                    {
                        DbId text = _labels[slot];
                        var doc = TextObjects.Of(text)!;
                        return new
                        {
                            slot, tag = _tags[slot], text = text.Value, parent = SceneDb.ObjAttachTo[text.Index].Value,
                            labelRef = _refs[slot], caption = PanelTextString(EditSelect.Joined(doc)),
                            vertices = doc.QuadVerts
                        };
                    }).ToArray()
                };
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _placed = _requested = _keysRequested = false;
            _keys?.ReleaseKeys();
            _video?.ReleaseVideo();
            _hint.Cut();
            if (_hintWindow != null) UiHost.Unregister(_hintWindow);
            _hintWindow = null;
            _hintBatch = null;
            foreach (DbId label in _labels)
                if (SceneDb.Objects.Valid(label)) TextObjects.Destroy(label);
            foreach (DbId button in _buttons)
                if (SceneDb.Objects.Valid(button)) DestroyModelObject(button);
            if (SceneDb.Objects.Valid(_panel)) DestroyModelObject(_panel);
            if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera);
            if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene);
            _disposed = true;
        }
    }
}
