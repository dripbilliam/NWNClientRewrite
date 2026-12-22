using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private DmTreePanel? _dmCreator, _dmChooser;
    private bool DmTreePlaced => _dmCreator?.Active == true || _dmChooser?.Active == true;
    internal object? DmCreatorStats => _dmCreator?.Stats;
    internal object? DmChooserStats => _dmChooser?.Stats;

    // Each publication identifies one panel. A delayed input from either
    // window must never find the other window, including after a modal.
    internal void OpenDmTree(int view, long owner, bool chooser)
    {
        if (view <= Math.Max(_dmCreator?.View ?? 0, _dmChooser?.View ?? 0))
            throw new InvalidOperationException("Reused DM tree publication.");
        ref var panel = ref (chooser ? ref _dmChooser : ref _dmCreator);
        panel ??= new DmTreePanel(this, chooser);
        panel.Open(view, owner);
    }

    internal DmTreePanel RequireDmTree(int view)
    {
        var panel = _dmCreator?.View == view ? _dmCreator : _dmChooser?.View == view ? _dmChooser : null;
        if (panel == null) throw new InvalidOperationException("Stale DM tree publication.");
        panel.Require(view);
        return panel;
    }

    private void RequestDmTrees()
    {
        var first = _dmCreator;
        var second = _dmChooser;
        if (first?.Order > second?.Order) (first, second) = (second, first);
        first?.Request();
        second?.Request();
    }

    // The two installed panels share a TreeViewBox. Creator gets a
    // hierarchical palette and Create button. Chooser gets disclosed areas.
    internal sealed class DmTreePanel(LiveArea area, bool chooser)
    {
        private DbId _scene, _camera, _panel, _tree, _close, _make;
        private DbId _resizeScene, _resizeCamera, _resizeBar;
        private int _minHeight;
        private DbId _rows, _clipCamera, _document, _highlight;
        private DbId _title, _buttonText;
        private readonly SheetRail _rail = new();
        private int _titleRef, _buttonRef;
        private int _view = -1, _presents, _selected = -1, _hover = -1;
        private int _next, _labels;
        private long _owner = -1;
        private bool _placed, _updating;
        private Vector4 _extent, _viewport;
        private System.Drawing.Rectangle _clip;

        private TextDoc Document => TextObjects.Of(_document) ??
            throw new InvalidOperationException("Missing DM tree document.");

        internal int Order { get; private set; }
        internal int View => _view;
        internal bool Active => _placed;
        internal void Presented() { if (_placed) ++_presents; }

        internal void Require(int view)
        {
            if (view != _view || !area.HasPlayerPanel(_owner) ||
                !Camera(_scene, _camera) || !Camera(_rows, _clipCamera) ||
                !Camera(_resizeScene, _resizeCamera) || !Child(_resizeBar, _resizeScene, _panel) ||
                !Child(_panel, _scene, default) ||
                !Child(_close, _scene, _panel) ||
                !Child(_tree, _scene, _panel) || !Child(_title, _scene, _panel) ||
                !chooser && (!Child(_make, _scene, _panel) || !Child(_buttonText, _scene, _make)) || !Child(_document, _rows, _tree))
                throw new InvalidOperationException("Stale DM tree view or detached control.");

            static bool Camera(DbId scene, DbId camera) => SceneDb.Scenes.Valid(scene) &&
                SceneDb.Cameras.Valid(camera) && SceneDb.CamScene[camera.Index] == scene;
            static bool Child(DbId id, DbId scene, DbId parent) => SceneDb.Objects.Valid(id) &&
                SceneDb.ObjScene[id.Index] == scene && SceneDb.ObjAttachTo[id.Index] == parent;
        }

        internal void Open(int view, long owner)
        {
            ObjectDisposedException.ThrowIf(area._disposed, area);
            if (view <= _view || !area.HasPlayerPanel(owner) || !GuiPass.Capturing || !_scene.IsNull)
                throw new InvalidOperationException("Invalid DM tree admission.");
            _owner = owner;
            _view = view;
            try
            {
                var root = area.JournalGui(chooser ? "dm_chooser" : "dm_creator");
                if (root.Get("Obj_Type")?.Integer != 3) throw new InvalidDataException("Invalid DM tree root.");
                var controls = JournalChildren(root);
                string model = JournalName(root, "Obj_ResRef"), tag = JournalName(root, "Obj_Tag");
                (_scene, _camera) = MapScene(model);
                _panel = PartyControl(model, _scene);
                // The original bar keeps the panel attachment after its model
                // is taken by the dedicated resize viewport.
                (_resizeScene, _resizeCamera) = MapScene(chooser ? "DMChooser_ResizebarViewport" : "DMCreator_ResizebarViewport");
                _resizeBar = PartyControl("ctl_chrsht_resiz", _scene, _panel, "resizebar");
                ObjectSlots.JoinScene(_resizeBar, Facade.ObjectShell(_resizeBar), _resizeScene, SceneDb.SceneFacade[_resizeScene.Index]);
                var close = Control("XButton", 1);
                var title = Control("Title", 5);
                var tree = Control("TreeViewBox", 8);
                Attach(ref _close, close);
                Attach(ref _tree, tree);
                SetScrollClip(_close, "up");
                var titleText = Caption(title);
                _titleRef = Reference(titleText);
                _title = TextObjects.Create(_scene, 1);
                ConfigureDialogText(_title, title, titleText, _panel, true, false);
                if (!chooser)
                {
                    var make = Control("CreateButton", 9);
                    Attach(ref _make, make);
                    SetScrollClip(_make, "disabled");
                    var buttonText = Caption(make);
                    _buttonRef = Reference(buttonText);
                    _buttonText = TextObjects.Create(_scene, 1);
                    CreateStorePager(_buttonText, _make, buttonText);
                }

                (_rows, _clipCamera) = MapScene(JournalName(tree, "Obj_ResRef"));
                _document = TextObjects.Create(_rows, -1);
                ConfigureDialogText(_document, tree, Caption(tree), _tree, false, false);
                TextSlots.SetColorSelected(_document, 1, 1, 0, 1);
                HitFeed.Fold();
                _viewport = ViewportBox();
                var frame = SheetBox(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMax[_panel.Index]);
                // Only the header is a mesh. The list backing is taller than the
                // screen and must stop at the installed bottom anchor.
                float bottom = -PanelHook(_tree, "bottom").Y / TextObjects.UnitPerPixel;
                _extent = new(MathF.Round(frame.X), 0, MathF.Round(frame.Z), MathF.Round(bottom));
                // Leave space for both arrows and a thumb between the two rail hooks.
                float rail = (PanelHook(_tree, "scrollmin").Y - PanelHook(_tree, "scrollmax").Y) / TextObjects.UnitPerPixel;
                float inset = _viewport.W - rail;
                _minHeight = (int)MathF.Ceiling(_extent.W - rail + inset);
                if (rail <= inset || inset <= 0) throw new InvalidDataException("Invalid DM tree rail.");
                Require(view);

                GffStruct Control(string name, int type)
                {
                    if (!controls.TryGetValue(name, out var source) || source.Get("Obj_Type")?.Integer != type ||
                        !tag.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException($"Missing or invalid DM tree control {name}.");
                    return source;
                }

                void Attach(ref DbId child, GffStruct source)
                {
                    child = PartyControl(JournalName(source, "Obj_ResRef"), _scene);
                    int anchor = JournalAnchor(_panel, JournalName(source, "Obj_Parent_Hook"));
                    ObjectSlots.AttachAt(child, Facade.ObjectShell(child), _panel, anchor, SceneDb.AttachTranslate);
                    PvpOffset(child, source, "Obj_");
                }

                static GffStruct Caption(GffStruct source) => source.Get("Obj_Caption")?.Struct ??
                    throw new InvalidDataException("Missing DM tree caption.");
                static int Reference(GffStruct caption) => caption.Get("Obj_StrRef")?.Integer is long id && id is >= 0 and <= int.MaxValue
                    ? (int)id : throw new InvalidDataException("Missing DM tree string reference.");
            }
            catch { Release(); throw; }
        }

        internal int Ref(int slot) => slot switch
        {
            1 => _titleRef, 2 when !chooser => _buttonRef, _ => throw new ArgumentOutOfRangeException(nameof(slot))
        };

        internal void SetLabel(int slot, string caption)
        {
            var label = slot switch
            {
                1 => _title, 2 when !chooser => _buttonText, _ => throw new ArgumentOutOfRangeException(nameof(slot))
            };
            if (string.IsNullOrEmpty(caption)) throw new InvalidDataException("Empty DM tree label.");
            TextSlots.SetText(label, PanelTextBytes(caption));
            TextSlots.RefreshDisplay(label);
            TextObjects.ShowAsManyLines(TextObjects.Of(label)!);
            _labels |= 1 << slot;
        }

        private void DetachSelection()
        {
            if (_selected >= 0)
                TextSlots.AttachModel(_document, default, _selected);
            _selected = -1;
        }

        internal void AddLine(int index, string caption)
        {
            if (index == 0)
            {
                DetachSelection();
                TextObjects.DeleteText(Document);
                _hover = -1;
                _next = 0;
                _updating = true;
            }
            if (!_updating || index != _next || caption.AsSpan().ContainsAny('\r','\n','\0'))
                throw new InvalidDataException("Invalid DM tree row input.");
            TextSlots.AddLine(_document, PanelTextBytes(caption));
            ++_next;
            if (Document.LineCount != _next)
                throw new InvalidDataException($"CX did not admit DM tree line {index}.");
        }

        internal void SelectLine(int count, int selected, int hovered)
        {
            if (count < 1 || count != _next || selected < -1 || selected >= count || hovered < -1 || hovered >= count)
                throw new InvalidDataException("Invalid DM tree selection.");
            if (_selected != selected)
            {
                DetachSelection();
                if (selected >= 0)
                {
                    if (_highlight.IsNull)
                    {
                        _highlight = PartyControl("gui_dm_hilit", _rows);
                        ObjectSlots.JoinScene(_highlight, Facade.ObjectShell(_highlight), default, 0);
                    }
                    TextSlots.AttachModel(_document, _highlight, selected);
                    if (TextSlots.GetAttachedModel(_document, selected) != _highlight)
                        throw new InvalidOperationException("CX refused the DM tree selection model.");
                    _selected = selected;
                }
            }
            if (_hover >= 0) TextSlots.SetLineColor(_document, _hover, 0);
            if (hovered >= 0) TextSlots.SetLineColor(_document, hovered, 1);
            _hover = hovered;
            TextSlots.RefreshDisplay(_document);
            _updating = false;
        }

        internal Vector4 Metrics(int top)
        {
            if (_updating || Document.LineCount == 0) throw new InvalidOperationException("Incomplete DM tree.");
            int step = checked((int)MathF.Round(TextSlots.GetLinePixelHeight(_document, 0)));
            return ScrollDocument(_document, Document, top, step, (int)MathF.Round(_viewport.W));
        }

        internal float BeginScroll(float time) => _rail.Begin(_scene, _tree, time);

        internal void SetScroll(float time, float offset, string up, string down) =>
            _rail.Set(time, offset, up, down);

        internal Vector4 Bounds(int slot)
        {
            if (slot == 3) return new(0, 0, _extent.Z, _extent.W);
            if (slot == 5) return new(0, 0, _extent.Z, _minHeight);
            HitFeed.Sync();
            Vector4 box;
            if (slot == 1)
            {
                Vector3 pos = SceneDb.ObjPos[_title.Index];
                var title = TextObjects.Of(_title)!;
                box = new Vector4(pos.X, -pos.Y, title.MaxWidth, title.MaxHeight) / TextObjects.UnitPerPixel;
            }
            else if (slot == 0 || !chooser && slot == 2)
            {
                var button = slot == 0 ? _close : _make;
                box = SheetBox(SceneDb.HitObjBMin[button.Index], SceneDb.HitObjBMax[button.Index]);
            }
            else if (slot == 4) box = ResizeBox();
            else if (slot == 16) box = _viewport;
            else if (slot is >= 17 and <= 22) box = _rail.Bounds(_tree, slot - 17);
            else if (slot >= 32 && slot - 32 < Document.LineCount)
            {
                box = BrowserPanel.TextRowBounds(_document, slot - 32, _viewport);
                if (box.W <= 0) return default;
            }
            else throw new ArgumentOutOfRangeException(nameof(slot));
            box.X -= _extent.X;
            box.Y -= _extent.Y;
            return box;
        }

        private Vector4 ViewportBox()
        {
            Vector3 a = PanelHook(_tree, "text0"), b = PanelHook(_tree, "text1");
            return SheetBox(Vector3.Min(a, b), Vector3.Max(a, b));
        }

        private Vector4 ResizeBox() =>
            SheetBox(SceneDb.HitObjBMin[_resizeBar.Index], SceneDb.HitObjBMax[_resizeBar.Index]);

        private void Resize(int height)
        {
            const float unit = TextObjects.UnitPerPixel;
            if (height < _minHeight) throw new InvalidDataException("Invalid DM tree height.");
            float dy = (_extent.W - height) * unit;
            Move(_panel, "resizebar");
            Move(_tree, "text1");
            Move(_tree, "scrollmax");
            DbAnim.ComposeFor(_resizeBar);
            if (TextSlots.AttachCornersToObjects(_document, _tree, "text0", "text1") == 0 ||
                Document is not { MaxWidth: > 0, MaxHeight: > 0 })
                throw new InvalidOperationException("CX refused the resized DM tree.");
            DbAnim.ComposeFor(_document);
            HitFeed.Fold();
            _extent.W = height;
            _viewport = ViewportBox();

            void Move(DbId model, string name) => SetSheetHookY(model, name, PanelHook(model, name).Y + dy);
        }

        internal void Place(int x, int y, int pressed, int hover, bool enabled, int height, int order)
        {
            if (order < 0 || chooser && (pressed == 2 || hover == 2 || enabled) ||
                _labels != (chooser ? 2 : 6) || _updating || Document.LineCount == 0 ||
                pressed is not (-1 or 0 or 2) || hover is not (-1 or 0 or 2))
                throw new InvalidOperationException("Incomplete DM tree window or invalid button state.");
            bool resized = height != _extent.W;
            if (resized) Resize(height);
            if (resized || !_placed || x != SceneDb.CamViewX[_camera.Index] || y != SceneDb.CamViewY[_camera.Index])
            {
                Place(_camera, _extent);
                Place(_clipCamera, _viewport);
                Place(_resizeCamera, ResizeBox());
                _presents = 0;
            }
            SetScrollClip(_close, pressed == 0 ? "down" : "up");
            Order = order;
            if (!chooser) SetScrollClip(_make, !enabled ? "disabled" : pressed == 2 ? "down" : hover == 2 ? "hilite" : "up");
            _placed = true;

            void Place(DbId camera, Vector4 box)
            {
                DbCamera.SetViewPort(camera, checked(x + (int)MathF.Round(box.X - _extent.X)),
                    checked(y + (int)MathF.Round(_extent.Y + _extent.W - box.Y - box.W)),
                    checked((int)MathF.Round(box.Z)), checked((int)MathF.Round(box.W)));
                DbCamera.SetPosition(camera, new(box.X * TextObjects.UnitPerPixel,
                    -(box.Y + box.W) * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
            }
        }

        internal int Pick(int x, int y)
        {
            if (!_placed || _presents == 0 || _updating) return -1;
            if (CastPanel(_resizeScene, _resizeCamera, x, y, out _) == _resizeBar) return 4;
            DbId hit = CastPanel(_scene, _camera, x, y, out int part);
            int rail = _rail.Pick(hit, part);
            if (rail >= 0) return 18 + rail;
            if (_clip.Contains(x, y))
            {
                var label = CastPanel(_rows, _clipCamera, x, y, out _, out var point);
                if (label == _document && TextSlots.MoveCaretTo(label, point) != 0)
                {
                    int line = TextSlots.GetCaretLinePos(label);
                    if ((uint)line < (uint)Document.LineCount) return 32 + line;
                }
                return 16;
            }
            if (hit == _close) return 0;
            if (hit == _title) return 1;
            if (!chooser && (hit == _make || hit == _buttonText)) return 2;
            return hit.IsNull ? -1 : 3;
        }

        internal void Request()
        {
            if (!_placed) return;
            Require(_view);
            if (_updating || _selected >= 0 && TextSlots.GetAttachedModel(_document, _selected) != _highlight)
                throw new InvalidOperationException("Incomplete DM tree or missing selection.");
            RequestGuiView(_scene, _camera);
            _clip = default;
            if (TextQuads.Build(Document) || Document.AttachedCount > 0)
            {
                RequestGuiView(_rows, _clipCamera);
                var frame = RenderSnapshot.Building;
                ref readonly var view = ref frame.Views[frame.ViewCount - 1];
                _clip = new(view.X, view.Y, view.W, view.H);
            }
            RequestGuiView(_resizeScene, _resizeCamera);
        }

        internal object? Stats => !_placed ? null : new
        {
            owner = _owner, view = _view, presents = _presents, titleRef = _titleRef, order = Order,
            recipe = _presents > 0 ? ResidentPanelRecipe(_panel) : -1,
            resizeRecipe = _presents > 0 ? ResidentPanelRecipe(_resizeBar) : -1,
            height = SceneDb.CamViewH[_camera.Index], viewportHeight = SceneDb.CamViewH[_clipCamera.Index],
            lines = Document.LineCount, vertices = Document.QuadVerts, selected = _selected,
            highlight = _selected >= 0 && TextSlots.GetAttachedModel(_document, _selected) == _highlight,
            top = DocumentMetrics(Document, 0, 0).Y
        };

        internal void Release()
        {
            _placed = _updating = false;
            _rail.Release();
            DetachSelection();
            if (SceneDb.Objects.Valid(_highlight)) DestroyModelObject(_highlight);
            if (SceneDb.Objects.Valid(_document)) TextObjects.Destroy(_document);
            if (SceneDb.Cameras.Valid(_clipCamera)) DestroySceneCamera(_clipCamera);
            if (SceneDb.Scenes.Valid(_rows)) DestroyScene(_rows);
            if (SceneDb.Objects.Valid(_title)) TextObjects.Destroy(_title);
            if (SceneDb.Objects.Valid(_buttonText)) TextObjects.Destroy(_buttonText);
            if (SceneDb.Objects.Valid(_tree)) DestroyModelObject(_tree);
            if (SceneDb.Objects.Valid(_close)) DestroyModelObject(_close);
            if (SceneDb.Objects.Valid(_make)) DestroyModelObject(_make);
            if (SceneDb.Cameras.Valid(_resizeCamera)) DestroySceneCamera(_resizeCamera);
            if (SceneDb.Objects.Valid(_resizeBar)) DestroyModelObject(_resizeBar);
            if (SceneDb.Scenes.Valid(_resizeScene)) DestroyScene(_resizeScene);
            _resizeScene = _resizeCamera = _resizeBar = default;
            if (SceneDb.Objects.Valid(_panel)) DestroyModelObject(_panel);
            if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera);
            if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene);
            _scene = _camera = _panel = _tree = _close = _make = default;
            _rows = _clipCamera = _document = _highlight = default;
            _title = _buttonText = default;
            _labels = _next = _presents = 0;
            _hover = -1;
            _owner = -1;
            _clip = default;
        }
    }
}
