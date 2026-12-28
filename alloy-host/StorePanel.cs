using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Radial;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The store and its modal are distinct authored GUI scenes. Both are owned
    // by the current store publication, including while the modal is closed.
    private static readonly int[] StoreButtons = [0, 1, 2, 3, 4, 5, 6, 7, 8, 14, 15];
    private static readonly int[] StoreLabels = [10, 11, 12, 14, 15, 16];
    private readonly DbId[] _storeControls = new DbId[18], _storeLabels = new DbId[17];
    private DbId _storeScene, _storeCamera, _storeConfirmScene, _storeConfirmCamera;
    private Vector4 _storeExtent, _storeConfirmExtent;
    private long _storeOwner = -1;
    private int _storeView = -1, _storeSerial, _storeTab, _storePage, _storePages;
    private int _storeFlags, _storePresents;
    private int? _storeIssued;
    private bool _storePlaced, _storeConfirmPlaced;

    private sealed record StoreStock(long Item, int X, int Y, int Width, int Height, int Stack,
        DbId Image, DbId Count, string Model, string[] Names, int[] Rows, IconKind Kind, bool Rotate);
    private readonly List<StoreStock> _storeItems = new();
    private DbId _storeDragScene, _storeDragCamera, _storeDragImage;
    private int _storeDragSlot = -1;

    internal void RequireStore(int view)
    {
        if (view != _storeView || !HasPlayerPanel(_storeOwner))
            throw new InvalidOperationException("Stale merchant view.");
        RequireScene(_storeScene, _storeCamera, _storeControls[13]);
        RequireScene(_storeConfirmScene, _storeConfirmCamera, _storeControls[17]);
        RequireScene(_storeTextScene, _storeTextCamera, _storeLabels[16]);

        static void RequireScene(DbId scene, DbId camera, DbId root)
        {
            if (!SceneDb.Scenes.Valid(scene) || !SceneDb.Cameras.Valid(camera) ||
                SceneDb.CamScene[camera.Index] != scene || !SceneDb.Objects.Valid(root) ||
                SceneDb.ObjScene[root.Index] != scene)
                throw new InvalidOperationException("Detached merchant panel.");
        }
    }

    internal void OpenStore(int view, long owner, int serial, int tab, int page, int pages)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (view < 0 || view <= _storeView || serial < 0 || (uint)tab >= 5 ||
            pages < 0 || (uint)page >= Math.Max(1, pages) || !HasPlayerPanel(owner) || !GuiPass.Capturing)
            throw new InvalidOperationException("Invalid or stale merchant admission.");
        if (_storeOwner != owner || _storeSerial != serial) ReleaseStore();
        else ReleaseStoreItems();
        _storeOwner = owner;
        _storeSerial = serial;
        _storeTab = tab;
        _storePage = page;
        _storePages = pages;
        _storeView = view;
        _storePlaced = _storeConfirmPlaced = false;
        _storeFlags = _storePresents = 0;
        _storeIssued = null;
        try
        {
            if (_storeScene.IsNull)
            {
                _storeExtent = CreateStorePanel("ingame_store", "pnl_store", 13,
                    [(0, "XButton"), (1, "ScrollUp"), (2, "ScrollDown"), (3, "ExamineButton"),
                     (9, "InvBox"), (10, "Title"), (11, "ScrollPageLabel"), (12, "ItemInfo")]);
                _storeConfirmExtent = CreateStorePanel("buysell_confirm", "pnl_st_ok", 17,
                    [(14, "OkButton"), (15, "CancelButton"), (16, "ItemDesc")]);
            }
            else
            {
                SetStoreLabel(12, "");
                SetStoreLabel(16, "");
            }
            RequireStore(view);
        }
        catch { ReleaseStore(); throw; }
    }

    private Vector4 CreateStorePanel(string resource, string model, int rootSlot, (int Slot, string Tag)[] entries)
    {
        GffStruct root = JournalGui(resource);
        string parent = JournalName(root, "Obj_Tag");
        if (root.Get("Obj_Type")?.Integer != 3 ||
            !model.Equals(JournalName(root, "Obj_ResRef"), StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"Invalid {resource}.gui panel.");
        var children = JournalChildren(root);
        var scene = MapScene(model.ToUpperInvariant());
        if (rootSlot == 13) (_storeScene, _storeCamera) = scene;
        else (_storeConfirmScene, _storeConfirmCamera) = scene;
        DbId panel = _storeControls[rootSlot] = PartyControl(model, scene.Scene);
        foreach (var (slot, tag) in entries)
        {
            if (!children.TryGetValue(tag, out var source) ||
                !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                source.Get("Obj_Type")?.Integer != (slot switch { 9 => 0, 10 or 12 => 5, 11 or 14 or 15 => 9, 16 => 8, _ => 1 }))
                throw new InvalidDataException($"Invalid {resource} control {tag}.");
            DbId control = panel;
            if (slot is not (10 or 12))
            {
                control = _storeControls[slot] = PartyControl(JournalName(source, "Obj_ResRef"), scene.Scene);
                int hook = JournalAnchor(panel, JournalName(source, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(control, Facade.ObjectShell(control), panel, hook, SceneDb.AttachTranslate);
                PvpOffset(control, source, "Obj_");
                if (slot <= 3 || slot is 14 or 15) SetScrollClip(control, "up");
            }
            if (slot is 10 or 11 or 12 or 14 or 15 or 16)
            {
                if (source.Get("Obj_Caption")?.Struct is not { } caption)
                    throw new InvalidDataException($"Missing {resource} caption {tag}.");
                if (slot == 16) (_storeTextScene, _storeTextCamera) = MapScene(JournalName(source, "Obj_ResRef"));
                DbId label = _storeLabels[slot] = TextObjects.Create(slot == 16 ? _storeTextScene : scene.Scene,
                    slot is 12 or 16 ? -1 : 1);
                if (slot != 11)
                    ConfigureDialogText(label, source, caption, control, slot is 10 or 12, slot is 12 or 16);
                else
                    CreateStorePager(label, control, caption);
            }
        }
        if (rootSlot == 13)
            for (int slot = 4; slot <= 8; ++slot)
            {
                DbId tab = _storeControls[slot] = PartyControl($"ctl_inv_sto_tab{slot - 3}", _storeScene,
                    slot == 4 ? panel : _storeControls[slot - 1], slot == 4 ? "tabs" : "next");
                SetScrollClip(tab, "uncheckedup");
            }
        HitFeed.Fold();
        Vector4 box = SheetBox(SceneDb.HitObjBMin[panel.Index], SceneDb.HitObjBMax[panel.Index]);
        return new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
    }

    private static void CreateStorePager(DbId label, DbId control, GffStruct caption)
    {
        // ctl_inv_sto_lbl supplies a single centre hook instead of two text corners.
        if (label.IsNull || TextSlots.SetFont(label, JournalName(caption, "AurString_Font")) < 0)
            throw new InvalidDataException("Missing merchant page font.");
        HitFeed.Fold();
        Vector3 size = SceneDb.HitObjBMax[control.Index] - SceneDb.HitObjBMin[control.Index];
        TextSlots.AttachToPart(label, control, JournalAnchor(control, "text"), 1);
        if (size.X <= 0 || size.Y <= 0 || TextSlots.SetPositionOffset(label, new(-size.X / 2, size.Y / 2, 0)) == 0)
            throw new InvalidOperationException("Missing merchant page area.");
        TextSlots.SetMaxWidth(label, size.X);
        TextSlots.SetMaxHeight(label, size.Y);
        TextSlots.SetTextWrapping(label, false);
        TextSlots.SetAlignment(label, JournalNumber(caption, "AurString_AlignH"));
        TextSlots.SetAlignmentVertical(label, JournalNumber(caption, "AurString_AlignV"));
        TextSlots.SetColorDefault(label, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
            JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
        DbAnim.ComposeFor(label);
    }

    internal void SetStoreLabel(int slot, string label)
    {
        if (!StoreLabels.Contains(slot) || (slot is not (12 or 16) && string.IsNullOrWhiteSpace(label)))
            throw new InvalidDataException("Invalid merchant label.");
        SetStoreText(_storeLabels[slot], label, slot is 12 or 16);
    }

    private static void SetStoreText(DbId text, string label, bool wrap)
        => SetStoreText(text, PanelTextBytes(label), wrap);

    private static void SetStoreText(DbId text, ReadOnlySpan<byte> bytes, bool wrap)
    {
        TextDoc doc = TextObjects.Of(text) ?? throw new InvalidOperationException("Missing CX panel text.");
        if (EditSelect.Joined(doc).SequenceEqual(bytes)) return;
        TextSlots.SetText(text, bytes);
        if (!EditSelect.Joined(doc).SequenceEqual(bytes))
            throw new InvalidDataException("Incomplete panel label.");
        TextSlots.RefreshDisplay(text);
        if (wrap) TextObjects.ShowAsManyLines(doc);
        DbAnim.ComposeFor(text);
    }

    // RepositionModel uses 33-pixel repository cells, integer halves and
    // bottom-up rows starting at the authored inv_box_10x10.icon hook.
    private static float StoreCentre(int cell, int span)
        => (cell * 33 + span * 33 / 2 + span / 2) * TextObjects.UnitPerPixel;

    internal void SetStoreItem(int slot, long item, int x, int y, int width, int height, int stack,
        string model, string[] names, ReadOnlySpan<int> rows, IconKind kind, bool rotate)
    {
        if (!Enum.IsDefined(kind) || _storePlaced || slot != 32 + _storeItems.Count || slot >= 132 || item is < 0 or 0x7f000000 or > uint.MaxValue ||
            _storeItems.Any(s => s.Item == item) || width is < 1 or > 10 || height is < 1 or > 10 ||
            x < 0 || x > 10 - width || y < 0 || y % 10 > 10 - height || stack < 1 ||
            model.Length is < 1 or > 16 || !model.StartsWith("gui_icon_", StringComparison.OrdinalIgnoreCase) ||
            names.Length is < 1 or > 6 || names.Any(n => string.IsNullOrWhiteSpace(n) || n.Length > 16) ||
            !rows.IsEmpty && rows.Length != names.Length * PltColors.Layers)
            throw new InvalidDataException($"Invalid merchant item {item} at slot {slot}.");
        foreach (int row in rows)
            if ((uint)row >= PltPalettes.Height) throw new InvalidDataException("Invalid merchant item palette.");

        DbId grid = _storeControls[9], count = default;
        DbId image = StoreImage(_storeScene, model, names, rows);
        try
        {
            int hook = JournalAnchor(grid, "icon");
            ObjectSlots.AttachAt(image, Facade.ObjectShell(image), grid, hook, SceneDb.AttachTranslate);
            Vector3 offset = new(StoreCentre(x, width), StoreCentre(y % 10, height), 0);
            if (TextSlots.SetPositionOffset(image, offset) == 0)
                throw new InvalidOperationException("CX refused merchant item placement.");
            DbAnim.ComposeFor(image);
            if (stack > 1)
            {
                count = TextObjects.Create(_storeScene, 1);
                string font = TextObjects.Of(_storeLabels[11])?.Font?.Name ??
                    throw new InvalidDataException("Missing merchant label font.");
                if (count.IsNull || TextSlots.SetFont(count, font) < 0)
                    throw new InvalidOperationException("CX refused merchant stack text.");
                TextSlots.AttachToPart(count, grid, hook, 1);
                Vector2 half = new Vector2(width, height) * (16 * TextObjects.UnitPerPixel);
                if (TextSlots.SetPositionOffset(count, offset + new Vector3(-half.X, half.Y, .1f)) == 0)
                    throw new InvalidOperationException("CX refused merchant stack placement.");
                TextSlots.SetMaxWidth(count, half.X * 2);
                TextSlots.SetMaxHeight(count, half.Y * 2);
                TextSlots.SetAlignment(count, 1);
                TextSlots.SetAlignmentVertical(count, 1);
                TextSlots.SetTextWrapping(count, false);
                TextSlots.SetColorDefault(count, 1, 1, 1, 1);
                SetStoreText(count, stack.ToString(System.Globalization.CultureInfo.InvariantCulture), false);
            }
            _storeItems.Add(new(item, x, y, width, height, stack, image, count, model, names, rows.ToArray(), kind, rotate));
        }
        catch
        {
            if (SceneDb.Objects.Valid(count)) TextObjects.Destroy(count);
            DestroyModelObject(image);
            throw;
        }
    }

#if NWNANALOG_STANDALONE
    internal int InventoryStoreView(uint owner) =>
        _storePlaced && !_storeConfirmPlaced && _storeOwner == owner ? _storeView : 0;

    internal (uint Oid, int W, int H, int View) InventoryStock(uint owner, uint item)
    {
        if (InventoryStoreView(owner) <= 0) return default;
        foreach (var stock in _storeItems)
            if (stock.Item == item) return (item, stock.Width, stock.Height, _storeView);
        return default;
    }
#endif

    internal void AdmitStoreMenuIcon(InventoryConnection inventory, uint item)
    {
        if (!_storePlaced || _storeConfirmPlaced || _storeOwner != inventory.Owner ||
            _storeItems.Find(s => s.Item == item) is not { } stock)
            throw new InvalidOperationException("Stale merchant item menu.");
        inventory.Icons.Set(item, stock.Kind, stock.Width, stock.Height, stock.Rotate, stock.Names, stock.Rows);
    }

    private static DbId StoreImage(DbId scene, string model, string[] names, ReadOnlySpan<int> rows)
    {
        DbId image = PartyControl(model, scene);
        try
        {
            for (int i = 0; i < names.Length; ++i)
            {
                var palette = rows.IsEmpty ? default : rows.Slice(i * PltColors.Layers, PltColors.Layers);
                if (ObjectTex.Replace(image, $"gui_replace{i + 1:00}", names[i], rows: palette,
                    kind: rows.IsEmpty ? TexKind.Plain : TexKind.Plt) <= 0)
                    throw new InvalidDataException($"Missing merchant image layer {i + 1} on {model}.");
            }
            return image;
        }
        catch { DestroyModelObject(image); throw; }
    }

    // The confirmation's ItemDesc model has text and scroll dummies only.
    // A second CX viewport clips its document at the two authored corners.
    private DbId _storeTextScene, _storeTextCamera;
    private readonly SheetRail _storeRail = new();
    private TextDoc StoreDocument => TextObjects.Of(_storeLabels[16]) ??
        throw new InvalidOperationException("Missing merchant confirmation text.");
    private int StoreTextHeight => (int)MathF.Round(StoreDocument.MaxHeight / TextObjects.UnitPerPixel);

    private void PlaceStoreDocument(int x, int y)
    {
        const float unit = TextObjects.UnitPerPixel;
        Vector3 a = PanelHook(_storeControls[16], "text0"), b = PanelHook(_storeControls[16], "text1");
        DbCamera.SetViewPort(_storeTextCamera, x + (int)MathF.Round(a.X / unit - _storeConfirmExtent.X),
            y + (int)MathF.Round(b.Y / unit + _storeConfirmExtent.Y + _storeConfirmExtent.W),
            (int)MathF.Round(StoreDocument.MaxWidth / unit), StoreTextHeight);
        DbCamera.SetPosition(_storeTextCamera, new(a.X, b.Y, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[_storeTextCamera.Index]);
    }

    internal Vector4 ScrollStore(int top)
    {
        if (!_storeConfirmPlaced) throw new InvalidOperationException("Merchant confirmation closed.");
        return ScrollDocument(_storeLabels[16], StoreDocument, top, 14, StoreTextHeight);
    }

    internal float BeginStoreScroll(float time)
    {
        if (!_storeConfirmPlaced) throw new InvalidOperationException("Merchant confirmation closed.");
        return _storeRail.Begin(_storeConfirmScene, _storeControls[16], time);
    }

    internal void SetStoreScroll(float time, float offset, string up, string down)
    {
        if (!_storeConfirmPlaced) throw new InvalidOperationException("Merchant confirmation closed.");
        _storeRail.Set(time, offset, up, down);
    }

    private static bool PlaceStoreCamera(DbId camera, Vector4 box, int x, int y, bool placed)
    {
        if (placed && SceneDb.CamViewX[camera.Index] == x && SceneDb.CamViewY[camera.Index] == y) return false;
        const float unit = TextObjects.UnitPerPixel;
        DbCamera.SetViewPort(camera, x, y, (int)box.Z, (int)box.W);
        DbCamera.SetPosition(camera, new(box.X * unit, -(box.Y + box.W) * unit, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
        return true;
    }

    internal void PlaceStore(int x, int y, int pressed, int hover, int flags, int confirmX, int confirmY)
    {
        bool Valid(int i) => i is >= -1 and <= 23 || i >= 32 && i - 32 < _storeItems.Count;
        if (!Valid(pressed) || !Valid(hover) || (flags & ~15) != 0)
            throw new InvalidDataException("Invalid merchant pointer state.");
        bool examine = (flags & 1) != 0, navigating = (flags & 2) != 0;
        bool confirm = (flags & 4) != 0, pending = (flags & 8) != 0;
        foreach (int i in StoreLabels)
            if (i != 12 && (i < 14 || confirm) && TextObjects.Of(_storeLabels[i]) is not { LineCount: > 0 })
                throw new InvalidDataException($"Missing merchant caption {i}.");

        bool changed = PlaceStoreCamera(_storeCamera, _storeExtent, x, y, _storePlaced);
        if (confirm)
        {
            ReleaseStoreDrag();
            if (PlaceStoreCamera(_storeConfirmCamera, _storeConfirmExtent, confirmX, confirmY, _storeConfirmPlaced))
            {
                PlaceStoreDocument(confirmX, confirmY);
                changed = true;
            }
        }
        else if (_storeConfirmPlaced) _storeRail.Release();
        if (changed || confirm != _storeConfirmPlaced)
        {
            _storePresents = 0;
            _storeIssued = null;
        }

        foreach (int slot in StoreButtons)
        {
            if (slot >= 14 && !confirm) continue;
            bool down = pressed == slot;
            string clip = slot switch
            {
                0 => down ? "down" : "up",
                1 or 2 when navigating || _storePages <= 1 => "disabled",
                >= 4 and <= 8 when navigating => "disabled",
                3 when hover == slot && !down && !examine => "hilite",
                >= 3 and <= 8 => (slot == 3 ? examine : slot == 4 + _storeTab)
                    ? down ? "checkeddown" : "checkedup"
                    : down ? "uncheckeddown" : "uncheckedup",
                14 when pending => "disabled",
                _ => down ? "down" : hover == slot ? "hilite" : "up"
            };
            SetScrollClip(_storeControls[slot], clip);
        }
        if (!_storePlaced || confirm && !_storeConfirmPlaced) HitFeed.Fold();
        _storeFlags = flags;
        _storePlaced = true;
        _storeConfirmPlaced = confirm;
    }

    internal Vector4 StoreBounds(int slot)
    {
        if ((uint)slot > 23 && (slot < 32 || slot - 32 >= _storeItems.Count))
            throw new ArgumentOutOfRangeException(nameof(slot));
        Vector4 extent = slot is >= 14 and <= 23 ? _storeConfirmExtent : _storeExtent;
        if (slot is 13 or 17) return new(0, 0, extent.Z, extent.W);
        Vector4 rect;
        if (slot is >= 18 and <= 23)
            rect = _storeRail.Bounds(_storeControls[16], slot - 18);
        else if (slot is 10 or 12 or 16)
        {
            DbId label = _storeLabels[slot];
            var doc = TextObjects.Of(label)!;
            Vector3 pos = SceneDb.ObjPos[label.Index];
            rect = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        }
        else
        {
            DbId obj = slot >= 32 ? _storeItems[slot - 32].Image : _storeControls[slot];
            // Stock replaced before the next frame can reuse slots already in
            // the dirty list. Fold checks their new marks even at the same count.
            if (!_storePlaced) HitFeed.Fold();
            else HitFeed.Sync();
            rect = SheetBox(SceneDb.HitObjBMin[obj.Index], SceneDb.HitObjBMax[obj.Index]);
        }
        rect.X -= extent.X;
        rect.Y -= extent.Y;
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 && slot is not (18 or 23) || rect.W <= 0)
            throw new InvalidDataException($"Empty CX merchant bounds {slot}.");
        return rect;
    }

    internal int PickStore(int x, int y)
    {
        if (!_storePlaced || _storePresents == 0) return -1;
        DbId hit;
        if (_storeConfirmPlaced)
        {
            hit = CastPanel(_storeConfirmScene, _storeConfirmCamera, x, y, out int part);
            int rail = _storeRail.Pick(hit, part);
            if (rail >= 0) return 19 + rail;
            if (CastPanel(_storeTextScene, _storeTextCamera, x, y, out _) == _storeLabels[16]) return 16;
        }
        else hit = CastPanel(_storeScene, _storeCamera, x, y, out _);
        if (hit.IsNull) return -1;
        int slot = Array.IndexOf(_storeLabels, hit);
        if (slot >= 0) return slot;
        slot = Array.IndexOf(_storeControls, hit);
        if (slot >= 0) return slot;
        int index = _storeItems.FindIndex(s => s.Image == hit || s.Count == hit);
        return index < 0 ? -1 : 32 + index;
    }

    internal void MoveStoreDrag(int slot, int x, int y, int width, int height)
    {
        if (slot == -1) { ReleaseStoreDrag(); return; }
        if (!_storePlaced || _storeConfirmPlaced || slot < 32 || slot - 32 >= _storeItems.Count ||
            width < 1 || height < 1 || (uint)x >= width || (uint)y >= height ||
            (_storeDragScene.IsNull ? _storePresents == 0 : slot != _storeDragSlot))
            throw new InvalidOperationException("Stale merchant drag.");
        try
        {
            if (_storeDragScene.IsNull)
            {
                StoreStock source = _storeItems[slot - 32];
                (_storeDragScene, _storeDragCamera) = MapScene("MouseOverlay");
                _storeDragSlot = slot;
                _storeDragImage = StoreImage(_storeDragScene, source.Model, source.Names, source.Rows);
            }
            DbCamera.SetViewPort(_storeDragCamera, 0, 0, width, height);
            DbCamera.SetPosition(_storeDragCamera, new(-x * TextObjects.UnitPerPixel,
                (y - height) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_storeDragCamera.Index]);
        }
        catch { ReleaseStoreDrag(); throw; }
    }

    private void RequestStoreView()
    {
        if (!_storePlaced) return;
        RequireStore(_storeView);
        RequestGuiView(_storeScene, _storeCamera);
        if (_storeConfirmPlaced)
        {
            RequestGuiView(_storeConfirmScene, _storeConfirmCamera);
            RequestGuiView(_storeTextScene, _storeTextCamera);
        }
    }

    internal object? StoreStats
    {
        get
        {
            if (_storeScene.IsNull) return null;
            int Recipe(DbId id) => _storePresents > 0 ? ResidentPanelRecipe(id) : -1;
            bool Active(int slot) => slot < 14 || _storeConfirmPlaced;
            var prompt = TextObjects.Of(_storeLabels[16])!;
            return new
            {
                view = _storeView, owner = _storeOwner, serial = _storeSerial, tab = _storeTab, page = _storePage,
                pages = _storePages, flags = _storeFlags, panel = _storeControls[13].Value, recipe = Recipe(_storeControls[13]),
                model = SceneDb.ObjModel[_storeControls[13].Index]?.Name, scene = _storeScene.Value, camera = _storeCamera.Value,
                x = SceneDb.CamViewX[_storeCamera.Index], y = SceneDb.CamViewY[_storeCamera.Index],
                grid = _storeControls[9].Value, pager = _storeControls[11].Value,
                presents = _storePresents, issued = _storeIssued,
                // Observe the shared item catalog only for the isolated
                // stock menu trial. The grid has distinct ObjectTex owners.
                menuItems = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_STORE_MENU") == "1" &&
                    Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_STORE_CHECK") == "1" &&
                    ItemArtwork.Standalone
                    ? _storeItems.Where(s => ItemArtwork.StandaloneItemCells(
                          (uint)s.Item, out _, out _)).Select(s => s.Item).ToArray()
                    : null,
                buttons = StoreButtons.Where(Active).Select(slot =>
                {
                    DbId button = _storeControls[slot];
                    return new { slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                        model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button), recipe = Recipe(button) };
                }).ToArray(),
                labels = StoreLabels.Where(Active).Select(slot =>
                {
                    DbId text = _storeLabels[slot];
                    var doc = TextObjects.Of(text)!;
                    return new { slot, text = text.Value, parent = SceneDb.ObjAttachTo[text.Index].Value,
                        caption = PanelTextString(EditSelect.Joined(doc)), vertices = doc.QuadVerts };
                }).ToArray(),
                items = _storeItems.Select((s, index) => new
                {
                    slot = 32 + index, item = s.Item, x = s.X, y = s.Y, width = s.Width, height = s.Height, stack = s.Stack,
                    image = s.Image.Value, model = SceneDb.ObjModel[s.Image.Index]?.Name, recipe = Recipe(s.Image),
                    parent = SceneDb.ObjAttachTo[s.Image.Index].Value, names = s.Names, rows = s.Rows,
                    count = s.Count.Value, vertices = s.Count.IsNull ? 0 : TextObjects.Of(s.Count)!.QuadVerts,
                    countCaption = s.Count.IsNull ? null : PanelTextString(EditSelect.Joined(TextObjects.Of(s.Count)!))
                }).ToArray(),
                confirmation = !_storeConfirmPlaced ? null : new
                {
                    scene = _storeConfirmScene.Value, camera = _storeConfirmCamera.Value, panel = _storeControls[17].Value,
                    model = SceneDb.ObjModel[_storeControls[17].Index]?.Name, recipe = Recipe(_storeControls[17]),
                    textScene = _storeTextScene.Value, textCamera = _storeTextCamera.Value,
                    body = _storeLabels[16].Value, vertices = prompt.QuadVerts, lines = prompt.LineCount, visible = prompt.VisibleLines,
                    top = DocumentMetrics(prompt, 14, StoreTextHeight).Y, rail = _storeRail.Stats
                },
                drag = _storeDragScene.IsNull ? null : new
                {
                    slot = _storeDragSlot, item = _storeItems[_storeDragSlot - 32].Item, scene = _storeDragScene.Value,
                    camera = _storeDragCamera.Value, image = _storeDragImage.Value, recipe = Recipe(_storeDragImage),
                    model = SceneDb.ObjModel[_storeDragImage.Index]?.Name
                }
            };
        }
    }

    private void ReleaseStoreDrag()
    {
        if (SceneDb.Objects.Valid(_storeDragImage)) DestroyModelObject(_storeDragImage);
        if (SceneDb.Cameras.Valid(_storeDragCamera)) DestroySceneCamera(_storeDragCamera);
        if (SceneDb.Scenes.Valid(_storeDragScene)) DestroyScene(_storeDragScene);
        _storeDragScene = _storeDragCamera = _storeDragImage = default;
        _storeDragSlot = -1;
    }

    private void ReleaseStoreItems()
    {
#if NWNANALOG_STANDALONE
        Inventory?.Input.ReleaseStock();
#endif
        ReleaseStoreDrag();
        _storeRail.Release();
        foreach (var stock in _storeItems)
        {
            if (SceneDb.Objects.Valid(stock.Count)) TextObjects.Destroy(stock.Count);
            if (SceneDb.Objects.Valid(stock.Image)) DestroyModelObject(stock.Image);
        }
        _storeItems.Clear();
    }

    internal void ReleaseStore()
    {
        _storePlaced = _storeConfirmPlaced = false;
        ReleaseStoreItems();
        foreach (DbId label in _storeLabels)
            if (SceneDb.Objects.Valid(label)) TextObjects.Destroy(label);
        Array.Clear(_storeLabels);
        // Retire the linked tab chain from its leaf, before either panel root.
        for (int i = 16; i >= 0; --i)
            if (i != 13 && SceneDb.Objects.Valid(_storeControls[i])) DestroyModelObject(_storeControls[i]);
        if (SceneDb.Objects.Valid(_storeControls[17])) DestroyModelObject(_storeControls[17]);
        if (SceneDb.Objects.Valid(_storeControls[13])) DestroyModelObject(_storeControls[13]);
        Array.Clear(_storeControls);
        if (SceneDb.Cameras.Valid(_storeTextCamera)) DestroySceneCamera(_storeTextCamera);
        if (SceneDb.Scenes.Valid(_storeTextScene)) DestroyScene(_storeTextScene);
        _storeTextCamera = _storeTextScene = default;
        if (SceneDb.Cameras.Valid(_storeConfirmCamera)) DestroySceneCamera(_storeConfirmCamera);
        if (SceneDb.Scenes.Valid(_storeConfirmScene)) DestroyScene(_storeConfirmScene);
        if (SceneDb.Cameras.Valid(_storeCamera)) DestroySceneCamera(_storeCamera);
        if (SceneDb.Scenes.Valid(_storeScene)) DestroyScene(_storeScene);
        _storeScene = _storeCamera = _storeConfirmScene = _storeConfirmCamera = default;
        _storeOwner = -1;
        _storeSerial = _storeFlags = _storePresents = 0;
        _storeIssued = null;
        // Preserve _storeView so delayed commands cannot reopen the retired publication.
    }
}
