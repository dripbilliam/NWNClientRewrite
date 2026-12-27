using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static readonly string[] BarterTags =
    [
        "XButton", "LeftAcceptBut", "LeftDeclineBut", "LeftCancelBut",
        "ExamineButton", "GoldButton", "RightAcceptBut", "RightDeclineBut",
        "PlayerItems", "BarterItems", "PlayerPortrait", "BarratorPortrait", "TitleText"
    ];
    private static readonly int[] BarterLabels = [1, 2, 3, 6, 7, 12];
    private readonly DbId[] _barterControls = new DbId[14], _barterLabels = new DbId[13];
    private readonly int[] _barterRefs = new int[13];
    private readonly List<(StoreStock Stock, bool Own)> _barterItems = new();
    private DbId _barterScene, _barterCamera, _barterDragScene, _barterDragCamera, _barterDragImage;
    private Vector4 _barterExtent;
    private long _barterOwner = -1;
    private int _barterView = -1, _barterSerial, _barterPresents, _barterFlags, _barterDragSlot = -1;
    private int? _barterIssued;
    private (int Slot, int X, int Y, int Width, int Height)? _barterPointer;
    private bool _barterPlaced;

    internal void RequireBarter(int view)
    {
        if (view != _barterView || !HasPlayerPanel(_barterOwner) ||
            !SceneDb.Scenes.Valid(_barterScene) || !SceneDb.Cameras.Valid(_barterCamera) ||
            SceneDb.CamScene[_barterCamera.Index] != _barterScene ||
            !SceneDb.Objects.Valid(_barterControls[13]) || SceneDb.ObjScene[_barterControls[13].Index] != _barterScene)
            throw new InvalidOperationException("Stale barter panel.");
    }

    internal void OpenBarter(int view, long owner, int serial)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view <= _barterView || serial <= 0 || !HasPlayerPanel(owner) || !GuiPass.Capturing)
            throw new InvalidOperationException("Invalid or stale barter admission.");
        if (owner != _barterOwner || serial != _barterSerial) ReleaseBarter();
        else ReleaseBarterItems();
        _barterView = view;
        _barterOwner = owner;
        _barterSerial = serial;
        try
        {
            if (_barterScene.IsNull) CreateBarterPanel();
            RequireBarter(view);
        }
        catch { ReleaseBarter(); throw; }
    }

    private void CreateBarterPanel()
    {
        var root = JournalGui("ingame_barter");
        string model = JournalName(root, "Obj_ResRef"), tag = JournalName(root, "Obj_Tag");
        if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_barter", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Invalid ingame_barter GUI.");
        var children = JournalChildren(root);
        (_barterScene, _barterCamera) = MapScene(model.ToUpperInvariant());
        DbId panel = _barterControls[13] = PartyControl(model, _barterScene);
        for (int slot = 0; slot < BarterTags.Length; ++slot)
        {
            int type = slot switch { 0 or 4 or 5 => 1, 8 or 9 or 10 or 11 => 0, 12 => 5, _ => 9 };
            if (!children.TryGetValue(BarterTags[slot], out var source) ||
                !tag.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                source.Get("Obj_Type")?.Integer != type)
                throw new InvalidDataException($"Invalid barter control {BarterTags[slot]}.");
            DbId control = panel;
            if (slot != 12)
            {
                control = _barterControls[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _barterScene);
                int anchor = JournalAnchor(panel, JournalName(source, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(control, Facade.ObjectShell(control), panel, anchor, SceneDb.AttachTranslate);
                PvpOffset(control, source, "Obj_");
                if (slot < 8) SetScrollClip(control, BarterClip(slot, -1, -1, 0));
            }
            if (!BarterLabels.Contains(slot)) continue;
            if (source.Get("Obj_Caption")?.Struct is not { } caption ||
                caption.Get("Obj_StrRef")?.Integer is not long reference || reference is < 0 or > int.MaxValue)
                throw new InvalidDataException($"Missing barter caption {BarterTags[slot]}.");
            // The game replaces the GUI's generic title with the tokenized partner title.
            _barterRefs[slot] = slot == 12 ? 0x1ab4 : (int)reference;
            DbId text = _barterLabels[slot] = TextObjects.Create(_barterScene, 1);
            if (slot == 12) ConfigureDialogText(text, source, caption, panel, true, false);
            // ctl_btr_btn_acpt has a single centred 'text' hook, like the store page label.
            else CreateStorePager(text, control, caption);
        }
        HitFeed.Fold();
        Vector4 box = SheetBox(SceneDb.HitObjBMin[panel.Index], SceneDb.HitObjBMax[panel.Index]);
        _barterExtent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
    }

    internal int BarterRef(int slot)
    {
        if (!BarterLabels.Contains(slot)) throw new ArgumentOutOfRangeException(nameof(slot));
        return _barterRefs[slot];
    }

    internal void SetBarterLabel(int slot, string label)
    {
        if (!BarterLabels.Contains(slot) || string.IsNullOrWhiteSpace(label))
            throw new InvalidDataException("Invalid barter caption.");
        SetStoreText(_barterLabels[slot], label, false);
    }

    internal void SetBarterPortrait(int slot, string resref)
    {
        if (slot is not (10 or 11) || resref.Length > 16)
            throw new InvalidDataException("Invalid barter portrait.");
        DbId portrait = _barterControls[slot];
        if (resref.Length == 0) ObjectTex.Restore(portrait);
        else if (ObjectTex.Replace(portrait, "gui_replace01", resref, kind: TexKind.Plain) != 1)
            throw new InvalidDataException($"Missing barter portrait texture slot {slot}.");
    }

    internal void SetBarterItem(int slot, long item, int x, int y, int width, int height, int stack,
        string model, string[] names, ReadOnlySpan<int> rows, IconKind kind, bool rotate, bool own)
    {
        if (_barterPlaced || slot != 32 + _barterItems.Count || slot >= 92 || item is < 0 or 0x7f000000 or > uint.MaxValue ||
            width is < 1 or > 3 || height is < 1 or > 10 || x < 0 || x > 3 - width || y < 0 || y > 10 - height ||
            stack < 1 || !Enum.IsDefined(kind) || model.Length is < 1 or > 16 ||
            !model.StartsWith("gui_icon_", StringComparison.OrdinalIgnoreCase) || names.Length is < 1 or > 6 ||
            names.Any(n => string.IsNullOrWhiteSpace(n) || n.Length > 16) ||
            !rows.IsEmpty && rows.Length != names.Length * PltColors.Layers)
            throw new InvalidDataException($"Invalid barter item {item} at slot {slot}.");
        foreach (int row in rows)
            if ((uint)row >= PltPalettes.Height) throw new InvalidDataException("Invalid barter item palette.");
        foreach (var (prior, local) in _barterItems)
            if (prior.Item == item || local == own && x < prior.X + prior.Width && prior.X < x + width &&
                y < prior.Y + prior.Height && prior.Y < y + height)
                throw new InvalidDataException($"Duplicate or overlapping barter item {item}.");

        DbId grid = _barterControls[own ? 8 : 9], count = default;
        DbId image = StoreImage(_barterScene, model, names, rows);
        try
        {
            int hook = JournalAnchor(grid, "icon");
            ObjectSlots.AttachAt(image, Facade.ObjectShell(image), grid, hook, SceneDb.AttachTranslate);
            Vector3 offset = new(StoreCentre(x, width), StoreCentre(y, height), 0);
            if (TextSlots.SetPositionOffset(image, offset) == 0)
                throw new InvalidOperationException("CX refused barter item placement.");
            DbAnim.ComposeFor(image);
            if (stack > 1)
            {
                count = TextObjects.Create(_barterScene, 1);
                string font = TextObjects.Of(_barterLabels[12])?.Font?.Name ??
                    throw new InvalidDataException("Missing barter label font.");
                if (count.IsNull || TextSlots.SetFont(count, font) < 0)
                    throw new InvalidOperationException("CX refused barter stack text.");
                TextSlots.AttachToPart(count, grid, hook, 1);
                Vector2 half = new Vector2(width, height) * (16 * TextObjects.UnitPerPixel);
                if (TextSlots.SetPositionOffset(count, offset + new Vector3(-half.X, half.Y, .1f)) == 0)
                    throw new InvalidOperationException("CX refused barter stack placement.");
                TextSlots.SetMaxWidth(count, half.X * 2);
                TextSlots.SetMaxHeight(count, half.Y * 2);
                TextSlots.SetAlignment(count, 1);
                TextSlots.SetAlignmentVertical(count, 1);
                TextSlots.SetTextWrapping(count, false);
                TextSlots.SetColorDefault(count, 1, 1, 1, 1);
                SetStoreText(count, stack.ToString(System.Globalization.CultureInfo.InvariantCulture), false);
            }
            _barterItems.Add((new StoreStock(item, x, y, width, height, stack, image, count, model, names,
                rows.ToArray(), kind, rotate), own));
        }
        catch
        {
            if (SceneDb.Objects.Valid(count)) TextObjects.Destroy(count);
            DestroyModelObject(image);
            throw;
        }
    }

    private static string BarterClip(int slot, int pressed, int hover, int flags)
    {
        bool disabled = (flags & (1 << (8 + slot))) != 0;
        bool check = (flags & (1 << slot)) != 0;
        bool down = !disabled && pressed == slot;
        return slot switch
        {
            0 => down ? "down" : "up",
            // These indicators represent the server's other participant even though they cannot be clicked.
            6 or 7 => check ? "checkedup" : "uncheckedup",
            _ when disabled => "disabled",
            4 or 5 when !down && !check && slot == hover => "hilite",
            1 or 2 or 4 => check ? down ? "checkeddown" : "checkedup" : down ? "uncheckeddown" : "uncheckedup",
            _ => down ? "down" : "up"
        };
    }

    internal void PlaceBarter(int x, int y, int pressed, int hover, int flags)
    {
        bool Valid(int slot) => slot is >= -1 and <= 13 || slot >= 32 && slot - 32 < _barterItems.Count;
        if (!Valid(pressed) || !Valid(hover) || (flags & ~0xffff) != 0)
            throw new InvalidDataException("Invalid barter input.");
        foreach (int slot in BarterLabels)
            if (TextObjects.Of(_barterLabels[slot]) is not { LineCount: > 0 })
                throw new InvalidDataException($"Missing barter caption {slot}.");
        if (PlaceStoreCamera(_barterCamera, _barterExtent, x, y, _barterPlaced))
        {
            _barterPresents = 0;
            _barterIssued = null;
        }
        for (int slot = 0; slot < 8; ++slot)
        {
            SetScrollClip(_barterControls[slot], BarterClip(slot, pressed, hover, flags));
            if (_barterLabels[slot].IsNull) continue;
            if (_barterPlaced && ((_barterFlags ^ flags) & (1 << (8 + slot))) == 0) continue;
            float level = slot is 6 or 7 || (flags & (1 << (8 + slot))) != 0 ? .6f : 1;
            TextSlots.SetColorDefault(_barterLabels[slot], level, level, level, 1);
            TextSlots.RefreshDisplay(_barterLabels[slot]);
        }
        if (!_barterPlaced) HitFeed.Fold();
        _barterPlaced = true;
        _barterFlags = flags;
    }

    internal Vector4 BarterBounds(int slot)
    {
        if (slot == 13) return new(0, 0, _barterExtent.Z, _barterExtent.W);
        Vector4 rect;
        if (slot == 12)
        {
            DbId label = _barterLabels[slot];
            var doc = TextObjects.Of(label)!;
            Vector3 pos = SceneDb.ObjPos[label.Index];
            rect = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        }
        else
        {
            if ((uint)slot > 11 && (slot < 32 || slot - 32 >= _barterItems.Count))
                throw new ArgumentOutOfRangeException(nameof(slot));
            DbId obj = slot >= 32 ? _barterItems[slot - 32].Stock.Image : _barterControls[slot];
            if (!_barterPlaced) HitFeed.Fold();
            else HitFeed.Sync();
            rect = SheetBox(SceneDb.HitObjBMin[obj.Index], SceneDb.HitObjBMax[obj.Index]);
        }
        rect.X -= _barterExtent.X;
        rect.Y -= _barterExtent.Y;
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Empty CX barter bounds {slot}.");
        return rect;
    }

    private int CastBarter(int x, int y, out Vector3 point)
    {
        point = default;
        if (!_barterPlaced || _barterPresents == 0) return -1;
        RequireBarter(_barterView);
        DbId hit = CastPanel(_barterScene, _barterCamera, x, y, out _, out point);
        if (hit.IsNull) return -1;
        int slot = Array.IndexOf(_barterLabels, hit);
        if (slot >= 0) return slot;
        slot = Array.IndexOf(_barterControls, hit);
        if (slot >= 0) return slot;
        int index = _barterItems.FindIndex(row => row.Stock.Image == hit || row.Stock.Count == hit);
        return index < 0 ? -1 : 32 + index;
    }

    internal int PickBarter(int x, int y) => CastBarter(x, y, out _);

    private bool HitOwnOffer(int x, int y, out Vector3 point, out Vector3 origin)
    {
        int slot = CastBarter(x, y, out point);
        origin = default;
        if (slot != 8 && (slot < 32 || !_barterItems[slot - 32].Own)) return false;
        // InventoryNative.Offer uses the grid object's world position, not the inset 'icon' hook.
        origin = SceneDb.ObjWorld[_barterControls[8].Index].Translation;
        return true;
    }

    // UiHost uses top-left physical pixels. CastPanel and the regular GUI binding use bottom-left.
    internal BarterGridHit? BarterHit(int x, int y)
    {
        if (!HitOwnOffer(x, SeamFrame.ScreenH - y, out var point, out var origin)) return null;
#if NWNANALOG_STANDALONE
        var items = new RustInvRect[_barterItems.Count(row => row.Own)];
        int next = 0;
        foreach (var (stock, own) in _barterItems)
            if (own) items[next++] = new RustInvRect
            {
                Oid = (uint)stock.Item, X = stock.X, Y = stock.Y, W = stock.Width, H = stock.Height
            };
        return new BarterGridHit(point.X, point.Y, origin.X, origin.Y, 3, 10, items);
#else
        var cells = new uint[3 * 10];
        Array.Fill(cells, InventoryModel.Invalid);
        foreach (var (stock, own) in _barterItems)
        {
            if (!own) continue;
            for (int row = stock.Y; row < stock.Y + stock.Height; ++row)
                Array.Fill(cells, (uint)stock.Item, row * 3 + stock.X, stock.Width);
        }
        return new BarterGridHit(point.X, point.Y, origin.X, origin.Y, 3, 10, cells);
#endif
    }

    internal int BarterCell(int x, int y, int width, int height)
    {
        if (width is < 1 or > 3 || height is < 1 or > 10 || !HitOwnOffer(x, y, out var point, out var origin))
            return -1;
        return InventoryWindow.DropCell(point.X, origin.X, width, 3) +
            3 * InventoryWindow.DropCell(point.Y, origin.Y, height, 10);
    }

    internal void MoveBarterDrag(int slot, int x, int y, int width, int height)
    {
        // The mouse can reach the bag and release before the next draw.
        // Publish the held source now. Only RequestBarterView touches the scene.
        _barterPointer = null;
#if NWNANALOG_STANDALONE
        Inventory?.Input.ReleaseOffer();
#endif
        if (slot == -1) return;
        if (!_barterPlaced || slot < 32 || slot - 32 >= _barterItems.Count || !_barterItems[slot - 32].Own ||
            width < 1 || height < 1 || (uint)x >= width || (uint)y >= height ||
            (_barterDragScene.IsNull && _barterPresents == 0))
            throw new InvalidOperationException("Stale barter drag.");
        _barterPointer = (slot, x, y, width, height);
#if NWNANALOG_STANDALONE
        var held = _barterItems[slot - 32].Stock;
        if (CameraPresented && Inventory is { } current && current.Owner == _barterOwner &&
            current.Input.BarterSerial == _barterSerial && current.Input.Items.TryGetValue((uint)held.Item, out var item) &&
            item.Possessor == current.Owner)
            current.Input.CaptureOffer(_barterView, (uint)held.Item, held.Width, held.Height);
#endif
    }

    private void PlaceBarterDrag()
    {
        if (_barterPointer is not { } pointer)
        {
            if (!_barterDragScene.IsNull) ReleaseBarterDrag();
            return;
        }
        var (slot, x, y, width, height) = pointer;
        if (!_barterDragScene.IsNull && slot != _barterDragSlot) ReleaseBarterDrag();
        try
        {
            if (_barterDragScene.IsNull)
            {
                var source = _barterItems[slot - 32].Stock;
                (_barterDragScene, _barterDragCamera) = MapScene("MouseOverlay");
                _barterDragSlot = slot;
                _barterDragImage = StoreImage(_barterDragScene, source.Model, source.Names, source.Rows);
            }
            DbCamera.SetViewPort(_barterDragCamera, 0, 0, width, height);
            DbCamera.SetPosition(_barterDragCamera, new(-x * TextObjects.UnitPerPixel,
                (y - height) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_barterDragCamera.Index]);
        }
        catch { ReleaseBarterDrag(); throw; }
    }

    private void RequestBarterView()
    {
        if (!_barterPlaced) return;
        RequireBarter(_barterView);
        PlaceBarterDrag();
        RequestGuiView(_barterScene, _barterCamera);
    }

    internal object? BarterStats
    {
        get
        {
            if (_barterScene.IsNull) return null;
            int Recipe(DbId id) => _barterPresents > 0 ? ResidentPanelRecipe(id) : -1;
            return new
            {
                view = _barterView, owner = _barterOwner, serial = _barterSerial, flags = _barterFlags,
                panel = _barterControls[13].Value, recipe = Recipe(_barterControls[13]),
                model = SceneDb.ObjModel[_barterControls[13].Index]?.Name, scene = _barterScene.Value, camera = _barterCamera.Value,
                x = SceneDb.CamViewX[_barterCamera.Index], y = SceneDb.CamViewY[_barterCamera.Index],
                presents = _barterPresents, issued = _barterIssued,
                buttons = Enumerable.Range(0, 8).Select(slot =>
                {
                    DbId button = _barterControls[slot];
                    return new { slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                        model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button), recipe = Recipe(button) };
                }).ToArray(),
                labels = BarterLabels.Select(slot =>
                {
                    DbId text = _barterLabels[slot];
                    var doc = TextObjects.Of(text)!;
                    return new { slot, text = text.Value, parent = SceneDb.ObjAttachTo[text.Index].Value,
                        caption = PanelTextString(EditSelect.Joined(doc)), vertices = doc.QuadVerts };
                }).ToArray(),
                grids = Enumerable.Range(8, 2).Select(slot =>
                {
                    DbId grid = _barterControls[slot];
                    return new { slot, grid = grid.Value, parent = SceneDb.ObjAttachTo[grid.Index].Value,
                        model = SceneDb.ObjModel[grid.Index]?.Name, recipe = Recipe(grid) };
                }).ToArray(),
                portraits = Enumerable.Range(10, 2).Select(slot =>
                {
                    DbId image = _barterControls[slot];
                    TexId texture = default;
                    int recipe = _barterPresents > 0 ? ResidentPanelRecipe(image, out texture, "PortraitPlane04") : -1;
                    return new { slot, image = image.Value, parent = SceneDb.ObjAttachTo[image.Index].Value,
                        model = SceneDb.ObjModel[image.Index]?.Name, portrait = texture.IsNull ? "" : TexRegistry.ResrefOf(texture),
                        recipe };
                }).ToArray(),
                items = _barterItems.Select((row, index) =>
                {
                    var s = row.Stock;
                    return new
                    {
                        slot = 32 + index, item = s.Item, own = row.Own, x = s.X, y = s.Y,
                        width = s.Width, height = s.Height, stack = s.Stack, image = s.Image.Value,
                        model = SceneDb.ObjModel[s.Image.Index]?.Name, recipe = Recipe(s.Image),
                        parent = SceneDb.ObjAttachTo[s.Image.Index].Value, names = s.Names, rows = s.Rows,
                        count = s.Count.Value, vertices = s.Count.IsNull ? 0 : TextObjects.Of(s.Count)!.QuadVerts,
                        countCaption = s.Count.IsNull ? null : PanelTextString(EditSelect.Joined(TextObjects.Of(s.Count)!))
                    };
                }).ToArray(),
                drag = _barterDragScene.IsNull ? null : new
                {
                    slot = _barterDragSlot, item = _barterItems[_barterDragSlot - 32].Stock.Item,
                    scene = _barterDragScene.Value, camera = _barterDragCamera.Value, image = _barterDragImage.Value,
                    model = SceneDb.ObjModel[_barterDragImage.Index]?.Name, recipe = Recipe(_barterDragImage)
                }
            };
        }
    }

    private void ReleaseBarterDrag()
    {
        if (SceneDb.Objects.Valid(_barterDragImage)) DestroyModelObject(_barterDragImage);
        if (SceneDb.Cameras.Valid(_barterDragCamera)) DestroySceneCamera(_barterDragCamera);
        if (SceneDb.Scenes.Valid(_barterDragScene)) DestroyScene(_barterDragScene);
        _barterDragScene = _barterDragCamera = _barterDragImage = default;
        _barterDragSlot = -1;
    }

    private void ReleaseBarterItems()
    {
        _barterPlaced = false;
        _barterPointer = null;
#if NWNANALOG_STANDALONE
        Inventory?.Input.ReleaseOffer();
#endif
        _barterPresents = _barterFlags = 0;
        _barterIssued = null;
        ReleaseBarterDrag();
        foreach (var (stock, _) in _barterItems)
        {
            if (SceneDb.Objects.Valid(stock.Count)) TextObjects.Destroy(stock.Count);
            if (SceneDb.Objects.Valid(stock.Image)) DestroyModelObject(stock.Image);
        }
        _barterItems.Clear();
    }

    internal void ReleaseBarter()
    {
        ReleaseBarterItems();
        foreach (DbId label in _barterLabels)
            if (SceneDb.Objects.Valid(label)) TextObjects.Destroy(label);
        Array.Clear(_barterLabels);
        Array.Clear(_barterRefs);
        // Child objects occupy slots 0..11. The panel root in slot 13 goes last.
        foreach (DbId control in _barterControls)
            if (SceneDb.Objects.Valid(control)) DestroyModelObject(control);
        Array.Clear(_barterControls);
        if (SceneDb.Cameras.Valid(_barterCamera)) DestroySceneCamera(_barterCamera);
        if (SceneDb.Scenes.Valid(_barterScene)) DestroyScene(_barterScene);
        _barterScene = _barterCamera = default;
        _barterOwner = -1;
        _barterSerial = 0;
        // Preserve the view counter to reject late writes after release.
    }
}
