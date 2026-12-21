using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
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
        private static readonly string[] Tags =
        [
            "NewButton", "LoadButton", "MultiButton", "MoviesButton",
            "OptionsButton", "ExitButton", "RepoNewsButton"
        ];
        private readonly SessionCatalog _catalog;
        private readonly DbId[] _buttons = new DbId[Tags.Length], _labels = new DbId[Tags.Length];
        private readonly int[] _refs = new int[Tags.Length];
        private DbId _scene, _camera, _panel;
        private Vector4 _extent;
        private int _enabled, _presents, _issued;
        private readonly Tooltip _hint = new();
        private Window? _hintWindow;
        private VertexBatch? _hintBatch;
        private int _hintVertices;
        private bool _placed, _requested, _disposed;

        internal int View { get; }

        internal PreMainPanel(SessionCatalog catalog, int view)
        {
            ArgumentNullException.ThrowIfNull(catalog);
            if (view < 0 || !GuiPass.Capturing || !ReferenceEquals(TexRegistry.SessionSource, catalog))
                throw new InvalidOperationException("Missing CX main menu view, GUI pass or active pregame catalog.");
            _catalog = catalog;
            View = view;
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
            byte[] data = _catalog.Read("pre_main", 2047) ?? throw new InvalidDataException("Missing pre_main.gui.");
            if (Gff.TryParse(data, out string? why) is not { FileType: "GUI " } gui)
                throw new InvalidDataException($"Invalid pre_main.gui: {why}");
            GffStruct root = gui.Top;
            string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
            if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_mainmenu", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid pre_main panel.");
            var children = JournalChildren(root);
            (_scene, _camera) = MapScene(model.ToUpperInvariant());
            _panel = PartyControl(model, _scene);
            for (int slot = 0; slot < Tags.Length; ++slot)
            {
                string tag = Tags[slot];
                if (!children.TryGetValue(tag, out var source) || source.Get("Obj_Type")?.Integer != 9 ||
                    !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                    source.Get("Obj_Caption")?.Struct is not { } caption)
                    throw new InvalidDataException($"Missing pre_main control or caption {tag}.");
                DbId button = _buttons[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _scene);
                int hook = JournalAnchor(_panel, JournalName(source, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(button, Facade.ObjectShell(button), _panel, hook, SceneDb.AttachTranslate);
                PvpOffset(button, source, "Obj_");
                SetScrollClip(button, "up");
                DbId text = _labels[slot] = TextObjects.Create(_scene, 1);
                ConfigureDialogText(text, source, caption, button, false, false);
                // The retail News button stores its literal caption without a StrRef.
                long reference = caption.Get("Obj_StrRef")?.Integer ?? -1;
                _refs[slot] = reference is -1 or uint.MaxValue ? -1 : checked((int)reference);
                if (_refs[slot] < 0) SetStoreText(text, JournalName(caption, "AurString_Text"), false);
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
            for (int slot = 0; slot < Tags.Length; ++slot)
            {
                DbId button = _buttons[slot], text = _labels[slot];
                if (!SceneDb.Objects.Valid(button) || SceneDb.ObjScene[button.Index] != _scene ||
                    SceneDb.ObjAttachTo[button.Index] != _panel || !SceneDb.Objects.Valid(text) ||
                    SceneDb.ObjScene[text.Index] != _scene || SceneDb.ObjAttachTo[text.Index] != button)
                    throw new InvalidOperationException($"Detached pre_main control {Tags[slot]}.");
            }
        }

        internal int LabelRef(int slot)
        {
            RequireActive();
            if ((uint)slot >= Tags.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            return _refs[slot];
        }

        internal void Label(int slot, string caption)
        {
            RequireActive();
            if ((uint)slot >= Tags.Length || string.IsNullOrWhiteSpace(caption))
                throw new InvalidDataException($"Invalid pre_main caption {slot}.");
            SetStoreText(_labels[slot], caption, false);
        }

        internal void Place(int x, int y, int pressed, int hover, int enabledMask)
        {
            RequireActive();
            if (pressed < -1 || pressed >= Tags.Length || hover < -1 || hover >= Tags.Length ||
                enabledMask < 0 || enabledMask >= 1 << Tags.Length)
                throw new InvalidDataException("Invalid pre_main button state.");
            int c = _camera.Index;
            if (!_placed || x != SceneDb.CamViewX[c] || y != SceneDb.CamViewY[c])
            {
                DbCamera.SetViewPort(_camera, x, y, (int)_extent.Z, (int)_extent.W);
                DbCamera.SetPosition(_camera, new(_extent.X * TextObjects.UnitPerPixel,
                    -(_extent.Y + _extent.W) * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[c]);
                _presents = _issued = 0;
            }
            for (int slot = 0; slot < Tags.Length; ++slot)
            {
                if (TextObjects.Of(_labels[slot]) is not { LineCount: > 0 })
                    throw new InvalidOperationException($"Missing pre_main caption {Tags[slot]}.");
                bool enabled = (enabledMask & (1 << slot)) != 0;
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
            if (slot == Tags.Length) return new(0, 0, _extent.Z, _extent.W);
            if ((uint)slot >= Tags.Length) throw new ArgumentOutOfRangeException(nameof(slot));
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
            if (hit == _panel) return Tags.Length;
            int slot = Array.IndexOf(_buttons, hit);
            return slot >= 0 ? slot : Array.IndexOf(_labels, hit);
        }

        internal void CutHint() => _hint.Cut();

        internal void PointHint(int slot, int x, int y, string description)
        {
            if ((uint)slot < Tags.Length && (_enabled & (1 << slot)) == 0 && description.Length > 0)
                _hint.Hover(Tags[slot], description, x, y, y);
            else _hint.Leave();
        }

        private void DrawHint()
        {
            _hintVertices = 0;
            if (!_requested || !GameGate.AtMainMenu || KnobPanelService.IsOpen)
            {
                _hint.Cut();
                return;
            }
            if (TextRig.Atlas is not { } face || !TextRig.Ready) return;
            var batch = _hintBatch ??= new VertexBatch(face.SolidU, face.SolidV);
            batch.Reset(face.SolidU, face.SolidV);
            _hint.Draw(batch, face, face.Ascent, PanelChrome.C(PanelChrome.ListBg), PanelChrome.Tx,
                TextRig.ViewportW, TextRig.ViewportH);
            if (batch.VertexCount == 0) return;
            var layer = UiHostService.Windows(UiLayer.Popup);
            int before = layer.VertN;
            TextRig.DrawBatch(batch.AsSpan(), batch.VertexCount);
            _hintVertices = (layer.VertN - before) / VertexBatch.Floats;
        }

        internal void RequestView()
        {
            RequireActive();
            if (!_placed) throw new InvalidOperationException("Unplaced pre_main view.");
            RequestGuiView(_scene, _camera);
            _requested = true;
        }

        internal void Presented()
        {
            RequireActive();
            if (!_requested || DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd'))
                throw new InvalidOperationException($"CX refused the pre_main view. {DbGui.Stats()}");
            _requested = false;
            _issued = DbGui.LastIssued;
            ++_presents;
        }

        private int Recipe(DbId id) => _presents > 0 ? ResidentPanelRecipe(id) : -1;

        internal object Stats
        {
            get
            {
                RequireActive();
                return new
                {
                    view = View, scene = _scene.Value, camera = _camera.Value, panel = _panel.Value,
                    model = SceneDb.ObjModel[_panel.Index]?.Name, recipe = Recipe(_panel),
                    x = SceneDb.CamViewX[_camera.Index], y = SceneDb.CamViewY[_camera.Index],
                    presents = _presents, issued = _issued, enabledMask = _enabled,
                    hint = _hint.Hovering, hintVertices = _hintVertices,
                    controls = _buttons.Select((button, slot) =>
                    {
                        DbId text = _labels[slot];
                        var doc = TextObjects.Of(text)!;
                        return new
                        {
                            slot, tag = Tags[slot], button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                            model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button),
                            enabled = (_enabled & (1 << slot)) != 0, recipe = Recipe(button),
                            labelRef = _refs[slot], text = text.Value, caption = PanelTextString(EditSelect.Joined(doc)),
                            vertices = doc.QuadVerts
                        };
                    }).ToArray()
                };
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _placed = _requested = false;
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
