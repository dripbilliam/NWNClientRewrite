using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The installed Creator tree is one StringGob. The palette supplies
    // entries. CX owns the line breaks, clipping, hits and selection model.
    private DbId _creatorScene, _creatorCamera, _creatorPanel, _creatorTree, _creatorClose, _creatorMake;
    private DbId _creatorResizeScene, _creatorResizeCamera, _creatorResizeBar;
    private int _creatorMinHeight;
    private DbId _creatorRows, _creatorClipCamera, _creatorDocument, _creatorHighlight;
    private DbId _creatorTitle, _creatorButtonText;
    private readonly SheetRail _creatorRail = new();
    private int _creatorTitleRef, _creatorButtonRef;
    private int _creatorView = -1, _creatorPresents, _creatorSelected = -1, _creatorHover = -1;
    private int _creatorNext, _creatorLabels;
    private long _creatorOwner = -1;
    private bool _creatorPlaced, _creatorUpdating;
    private Vector4 _creatorExtent, _creatorViewport;
    private System.Drawing.Rectangle _creatorClip;

    private TextDoc CreatorText => TextObjects.Of(_creatorDocument) ??
        throw new InvalidOperationException("Missing Creator tree document.");

    internal void RequireDmCreator(int view)
    {
        if (view != _creatorView || !HasPlayerPanel(_creatorOwner) ||
            !Camera(_creatorScene, _creatorCamera) || !Camera(_creatorRows, _creatorClipCamera) ||
            !Camera(_creatorResizeScene, _creatorResizeCamera) || !Child(_creatorResizeBar, _creatorResizeScene, _creatorPanel) ||
            !Child(_creatorPanel, _creatorScene, default) ||
            !Child(_creatorMake, _creatorScene, _creatorPanel) || !Child(_creatorClose, _creatorScene, _creatorPanel) ||
            !Child(_creatorTree, _creatorScene, _creatorPanel) || !Child(_creatorTitle, _creatorScene, _creatorPanel) ||
            !Child(_creatorButtonText, _creatorScene, _creatorMake) || !Child(_creatorDocument, _creatorRows, _creatorTree))
            throw new InvalidOperationException("Stale Creator view or detached control.");

        static bool Camera(DbId scene, DbId camera) => SceneDb.Scenes.Valid(scene) &&
            SceneDb.Cameras.Valid(camera) && SceneDb.CamScene[camera.Index] == scene;
        static bool Child(DbId id, DbId scene, DbId parent) => SceneDb.Objects.Valid(id) &&
            SceneDb.ObjScene[id.Index] == scene && SceneDb.ObjAttachTo[id.Index] == parent;
    }

    internal void OpenDmCreator(int view, long owner)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view <= _creatorView || !HasPlayerPanel(owner) || !GuiPass.Capturing || !_creatorScene.IsNull)
            throw new InvalidOperationException("Invalid Creator admission.");
        _creatorOwner = owner;
        _creatorView = view;
        try
        {
            var root = JournalGui("dm_creator");
            if (root.Get("Obj_Type")?.Integer != 3) throw new InvalidDataException("Invalid DM Creator root.");
            var controls = JournalChildren(root);
            string model = JournalName(root, "Obj_ResRef"), tag = JournalName(root, "Obj_Tag");
            (_creatorScene, _creatorCamera) = MapScene(model);
            _creatorPanel = PartyControl(model, _creatorScene);
            // The original bar keeps the panel attachment after its model
            // is taken by the dedicated resize viewport.
            (_creatorResizeScene, _creatorResizeCamera) = MapScene("DMCreator_ResizebarViewport");
            _creatorResizeBar = PartyControl("ctl_chrsht_resiz", _creatorScene, _creatorPanel, "resizebar");
            ObjectSlots.JoinScene(_creatorResizeBar, Facade.ObjectShell(_creatorResizeBar), _creatorResizeScene, SceneDb.SceneFacade[_creatorResizeScene.Index]);
            var close = Control("XButton", 1);
            var make = Control("CreateButton", 9);
            var title = Control("Title", 5);
            var tree = Control("TreeViewBox", 8);
            Attach(ref _creatorClose, close);
            Attach(ref _creatorMake, make);
            Attach(ref _creatorTree, tree);
            SetScrollClip(_creatorClose, "up");
            SetScrollClip(_creatorMake, "disabled");
            var titleText = Caption(title);
            var buttonText = Caption(make);
            _creatorTitleRef = Reference(titleText);
            _creatorButtonRef = Reference(buttonText);
            _creatorTitle = TextObjects.Create(_creatorScene, 1);
            ConfigureDialogText(_creatorTitle, title, titleText, _creatorPanel, true, false);
            _creatorButtonText = TextObjects.Create(_creatorScene, 1);
            CreateStorePager(_creatorButtonText, _creatorMake, buttonText);

            (_creatorRows, _creatorClipCamera) = MapScene(JournalName(tree, "Obj_ResRef"));
            _creatorDocument = TextObjects.Create(_creatorRows, -1);
            ConfigureDialogText(_creatorDocument, tree, Caption(tree), _creatorTree, false, false);
            TextSlots.SetColorSelected(_creatorDocument, 1, 1, 0, 1);
            HitFeed.Fold();
            _creatorViewport = CreatorViewport();
            var frame = SheetBox(SceneDb.HitObjBMin[_creatorPanel.Index], SceneDb.HitObjBMax[_creatorPanel.Index]);
            // Only the header is a mesh. The list backing is taller than the
            // screen and must stop at the installed bottom anchor.
            float bottom = -PanelHook(_creatorTree, "bottom").Y / TextObjects.UnitPerPixel;
            _creatorExtent = new(MathF.Round(frame.X), 0, MathF.Round(frame.Z), MathF.Round(bottom));
            // Leave space for both arrows and a thumb between the two rail hooks.
            float rail = (PanelHook(_creatorTree, "scrollmin").Y - PanelHook(_creatorTree, "scrollmax").Y) / TextObjects.UnitPerPixel;
            float inset = _creatorViewport.W - rail;
            _creatorMinHeight = (int)MathF.Ceiling(_creatorExtent.W - rail + inset);
            if (rail <= inset || inset <= 0) throw new InvalidDataException("Invalid Creator tree rail.");
            RequireDmCreator(view);

            GffStruct Control(string name, int type)
            {
                if (!controls.TryGetValue(name, out var source) || source.Get("Obj_Type")?.Integer != type ||
                    !tag.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Missing or invalid DM Creator control {name}.");
                return source;
            }

            void Attach(ref DbId child, GffStruct source)
            {
                child = PartyControl(JournalName(source, "Obj_ResRef"), _creatorScene);
                int anchor = JournalAnchor(_creatorPanel, JournalName(source, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(child, Facade.ObjectShell(child), _creatorPanel, anchor, SceneDb.AttachTranslate);
                PvpOffset(child, source, "Obj_");
            }

            static GffStruct Caption(GffStruct source) => source.Get("Obj_Caption")?.Struct ??
                throw new InvalidDataException("Missing Creator caption.");
            static int Reference(GffStruct caption) => caption.Get("Obj_StrRef")?.Integer is long id && id is >= 0 and <= int.MaxValue
                ? (int)id : throw new InvalidDataException("Missing Creator string reference.");
        }
        catch { ReleaseDmCreator(); throw; }
    }

    internal int DmCreatorRef(int slot) => slot switch
    {
        1 => _creatorTitleRef, 2 => _creatorButtonRef, _ => throw new ArgumentOutOfRangeException(nameof(slot))
    };

    internal void SetDmCreatorLabel(int slot, string caption)
    {
        var label = slot switch
        {
            1 => _creatorTitle, 2 => _creatorButtonText, _ => throw new ArgumentOutOfRangeException(nameof(slot))
        };
        if (string.IsNullOrEmpty(caption)) throw new InvalidDataException("Empty Creator label.");
        TextSlots.SetText(label, PanelTextBytes(caption));
        TextSlots.RefreshDisplay(label);
        TextObjects.ShowAsManyLines(TextObjects.Of(label)!);
        _creatorLabels |= 1 << slot;
    }

    private void DetachCreatorSelection()
    {
        if (_creatorSelected >= 0)
            TextSlots.AttachModel(_creatorDocument, default, _creatorSelected);
        _creatorSelected = -1;
    }

    internal void AddDmCreatorLine(int index, string caption)
    {
        if (index == 0)
        {
            DetachCreatorSelection();
            TextObjects.DeleteText(CreatorText);
            _creatorHover = -1;
            _creatorNext = 0;
            _creatorUpdating = true;
        }
        if (!_creatorUpdating || index != _creatorNext || caption.AsSpan().ContainsAny('\r','\n','\0'))
            throw new InvalidDataException("Invalid Creator row input.");
        TextSlots.AddLine(_creatorDocument, PanelTextBytes(caption));
        ++_creatorNext;
        if (CreatorText.LineCount != _creatorNext)
            throw new InvalidDataException($"CX did not admit Creator line {index}.");
    }

    internal void SelectDmCreatorLine(int count, int selected, int hovered)
    {
        if (count < 1 || count != _creatorNext || selected < -1 || selected >= count || hovered < -1 || hovered >= count)
            throw new InvalidDataException("Invalid Creator tree selection.");
        if (_creatorSelected != selected)
        {
            DetachCreatorSelection();
            if (selected >= 0)
            {
                if (_creatorHighlight.IsNull)
                {
                    _creatorHighlight = PartyControl("gui_dm_hilit", _creatorRows);
                    ObjectSlots.JoinScene(_creatorHighlight, Facade.ObjectShell(_creatorHighlight), default, 0);
                }
                TextSlots.AttachModel(_creatorDocument, _creatorHighlight, selected);
                if (TextSlots.GetAttachedModel(_creatorDocument, selected) != _creatorHighlight)
                    throw new InvalidOperationException("CX refused the Creator selection model.");
                _creatorSelected = selected;
            }
        }
        if (_creatorHover >= 0) TextSlots.SetLineColor(_creatorDocument, _creatorHover, 0);
        if (hovered >= 0) TextSlots.SetLineColor(_creatorDocument, hovered, 1);
        _creatorHover = hovered;
        TextSlots.RefreshDisplay(_creatorDocument);
        _creatorUpdating = false;
    }

    internal Vector4 DmCreatorMetrics(int top)
    {
        if (_creatorUpdating || CreatorText.LineCount == 0) throw new InvalidOperationException("Incomplete Creator tree.");
        int step = checked((int)MathF.Round(TextSlots.GetLinePixelHeight(_creatorDocument, 0)));
        return ScrollDocument(_creatorDocument, CreatorText, top, step, (int)MathF.Round(_creatorViewport.W));
    }

    internal float BeginDmCreatorScroll(float time) => _creatorRail.Begin(_creatorScene, _creatorTree, time);

    internal void SetDmCreatorScroll(float time, float offset, string up, string down) =>
        _creatorRail.Set(time, offset, up, down);

    internal Vector4 DmCreatorBounds(int slot)
    {
        if (slot == 3) return new(0, 0, _creatorExtent.Z, _creatorExtent.W);
        if (slot == 5) return new(0, 0, _creatorExtent.Z, _creatorMinHeight);
        HitFeed.Sync();
        Vector4 box;
        if (slot == 1)
        {
            Vector3 pos = SceneDb.ObjPos[_creatorTitle.Index];
            var title = TextObjects.Of(_creatorTitle)!;
            box = new Vector4(pos.X, -pos.Y, title.MaxWidth, title.MaxHeight) / TextObjects.UnitPerPixel;
        }
        else if (slot is 0 or 2)
        {
            var button = slot == 0 ? _creatorClose : _creatorMake;
            box = SheetBox(SceneDb.HitObjBMin[button.Index], SceneDb.HitObjBMax[button.Index]);
        }
        else if (slot == 4) box = CreatorResizeBox();
        else if (slot == 16) box = _creatorViewport;
        else if (slot is >= 17 and <= 22) box = _creatorRail.Bounds(_creatorTree, slot - 17);
        else if (slot >= 32 && slot - 32 < CreatorText.LineCount)
        {
            box = BrowserPanel.TextRowBounds(_creatorDocument, slot - 32, _creatorViewport);
            if (box.W <= 0) return default;
        }
        else throw new ArgumentOutOfRangeException(nameof(slot));
        box.X -= _creatorExtent.X;
        box.Y -= _creatorExtent.Y;
        return box;
    }

    private Vector4 CreatorViewport()
    {
        Vector3 a = PanelHook(_creatorTree, "text0"), b = PanelHook(_creatorTree, "text1");
        return SheetBox(Vector3.Min(a, b), Vector3.Max(a, b));
    }

    private Vector4 CreatorResizeBox() =>
        SheetBox(SceneDb.HitObjBMin[_creatorResizeBar.Index], SceneDb.HitObjBMax[_creatorResizeBar.Index]);

    private void ResizeCreator(int height)
    {
        const float unit = TextObjects.UnitPerPixel;
        if (height < _creatorMinHeight) throw new InvalidDataException("Invalid Creator height.");
        float dy = (_creatorExtent.W - height) * unit;
        Move(_creatorPanel, "resizebar");
        Move(_creatorTree, "text1");
        Move(_creatorTree, "scrollmax");
        DbAnim.ComposeFor(_creatorResizeBar);
        if (TextSlots.AttachCornersToObjects(_creatorDocument, _creatorTree, "text0", "text1") == 0 ||
            CreatorText is not { MaxWidth: > 0, MaxHeight: > 0 })
            throw new InvalidOperationException("CX refused the resized Creator tree.");
        DbAnim.ComposeFor(_creatorDocument);
        HitFeed.Fold();
        _creatorExtent.W = height;
        _creatorViewport = CreatorViewport();

        void Move(DbId model, string name) => SetSheetHookY(model, name, PanelHook(model, name).Y + dy);
    }

    internal void PlaceDmCreator(int x, int y, int pressed, int hover, bool enabled, int height)
    {
        if (_creatorLabels != 6 || _creatorUpdating || CreatorText.LineCount == 0 ||
            pressed is not (-1 or 0 or 2) || hover is not (-1 or 0 or 2))
            throw new InvalidOperationException("Incomplete Creator window or invalid button state.");
        bool resized = height != _creatorExtent.W;
        if (resized) ResizeCreator(height);
        if (resized || !_creatorPlaced || x != SceneDb.CamViewX[_creatorCamera.Index] || y != SceneDb.CamViewY[_creatorCamera.Index])
        {
            Place(_creatorCamera, _creatorExtent);
            Place(_creatorClipCamera, _creatorViewport);
            Place(_creatorResizeCamera, CreatorResizeBox());
            _creatorPresents = 0;
        }
        SetScrollClip(_creatorClose, pressed == 0 ? "down" : "up");
        SetScrollClip(_creatorMake, !enabled ? "disabled" : pressed == 2 ? "down" : hover == 2 ? "hilite" : "up");
        _creatorPlaced = true;

        void Place(DbId camera, Vector4 box)
        {
            DbCamera.SetViewPort(camera, checked(x + (int)MathF.Round(box.X - _creatorExtent.X)),
                checked(y + (int)MathF.Round(_creatorExtent.Y + _creatorExtent.W - box.Y - box.W)),
                checked((int)MathF.Round(box.Z)), checked((int)MathF.Round(box.W)));
            DbCamera.SetPosition(camera, new(box.X * TextObjects.UnitPerPixel,
                -(box.Y + box.W) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
        }
    }

    internal int PickDmCreator(int x, int y)
    {
        if (!_creatorPlaced || _creatorPresents == 0 || _creatorUpdating) return -1;
        if (CastPanel(_creatorResizeScene, _creatorResizeCamera, x, y, out _) == _creatorResizeBar) return 4;
        DbId hit = CastPanel(_creatorScene, _creatorCamera, x, y, out int part);
        int rail = _creatorRail.Pick(hit, part);
        if (rail >= 0) return 18 + rail;
        if (_creatorClip.Contains(x, y))
        {
            var label = CastPanel(_creatorRows, _creatorClipCamera, x, y, out _, out var point);
            if (label == _creatorDocument && TextSlots.MoveCaretTo(label, point) != 0)
            {
                int line = TextSlots.GetCaretLinePos(label);
                if ((uint)line < (uint)CreatorText.LineCount) return 32 + line;
            }
            return 16;
        }
        if (hit == _creatorClose) return 0;
        if (hit == _creatorTitle) return 1;
        if (hit == _creatorMake || hit == _creatorButtonText) return 2;
        return hit.IsNull ? -1 : 3;
    }

    private void RequestDmCreator()
    {
        if (!_creatorPlaced) return;
        RequireDmCreator(_creatorView);
        if (_creatorUpdating || _creatorSelected >= 0 && TextSlots.GetAttachedModel(_creatorDocument, _creatorSelected) != _creatorHighlight)
            throw new InvalidOperationException("Incomplete Creator tree or missing selection.");
        RequestGuiView(_creatorScene, _creatorCamera);
        _creatorClip = default;
        if (TextQuads.Build(CreatorText) || CreatorText.AttachedCount > 0)
        {
            RequestGuiView(_creatorRows, _creatorClipCamera);
            var frame = RenderSnapshot.Building;
            ref readonly var view = ref frame.Views[frame.ViewCount - 1];
            _creatorClip = new(view.X, view.Y, view.W, view.H);
        }
        RequestGuiView(_creatorResizeScene, _creatorResizeCamera);
    }

    internal object? DmCreatorStats => !_creatorPlaced ? null : new
    {
        owner = _creatorOwner, view = _creatorView, presents = _creatorPresents,
        recipe = _creatorPresents > 0 ? ResidentPanelRecipe(_creatorPanel) : -1,
        resizeRecipe = _creatorPresents > 0 ? ResidentPanelRecipe(_creatorResizeBar) : -1,
        height = SceneDb.CamViewH[_creatorCamera.Index], viewportHeight = SceneDb.CamViewH[_creatorClipCamera.Index],
        lines = CreatorText.LineCount, vertices = CreatorText.QuadVerts, selected = _creatorSelected,
        highlight = _creatorSelected >= 0 && TextSlots.GetAttachedModel(_creatorDocument, _creatorSelected) == _creatorHighlight,
        top = DocumentMetrics(CreatorText, 0, 0).Y
    };

    internal void ReleaseDmCreator()
    {
        _creatorPlaced = _creatorUpdating = false;
        _creatorRail.Release();
        DetachCreatorSelection();
        if (SceneDb.Objects.Valid(_creatorHighlight)) DestroyModelObject(_creatorHighlight);
        if (SceneDb.Objects.Valid(_creatorDocument)) TextObjects.Destroy(_creatorDocument);
        if (SceneDb.Cameras.Valid(_creatorClipCamera)) DestroySceneCamera(_creatorClipCamera);
        if (SceneDb.Scenes.Valid(_creatorRows)) DestroyScene(_creatorRows);
        if (SceneDb.Objects.Valid(_creatorTitle)) TextObjects.Destroy(_creatorTitle);
        if (SceneDb.Objects.Valid(_creatorButtonText)) TextObjects.Destroy(_creatorButtonText);
        if (SceneDb.Objects.Valid(_creatorTree)) DestroyModelObject(_creatorTree);
        if (SceneDb.Objects.Valid(_creatorClose)) DestroyModelObject(_creatorClose);
        if (SceneDb.Objects.Valid(_creatorMake)) DestroyModelObject(_creatorMake);
        if (SceneDb.Cameras.Valid(_creatorResizeCamera)) DestroySceneCamera(_creatorResizeCamera);
        if (SceneDb.Objects.Valid(_creatorResizeBar)) DestroyModelObject(_creatorResizeBar);
        if (SceneDb.Scenes.Valid(_creatorResizeScene)) DestroyScene(_creatorResizeScene);
        _creatorResizeScene = _creatorResizeCamera = _creatorResizeBar = default;
        if (SceneDb.Objects.Valid(_creatorPanel)) DestroyModelObject(_creatorPanel);
        if (SceneDb.Cameras.Valid(_creatorCamera)) DestroySceneCamera(_creatorCamera);
        if (SceneDb.Scenes.Valid(_creatorScene)) DestroyScene(_creatorScene);
        _creatorScene = _creatorCamera = _creatorPanel = _creatorTree = _creatorClose = _creatorMake = default;
        _creatorRows = _creatorClipCamera = _creatorDocument = _creatorHighlight = default;
        _creatorTitle = _creatorButtonText = default;
        _creatorLabels = _creatorNext = _creatorPresents = 0;
        _creatorHover = -1;
        _creatorOwner = -1;
        _creatorClip = default;
    }
}
