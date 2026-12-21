using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SheetRow(int generation, int view, int page, int entryId, int definitionId,
        byte* label, byte* icon, byte* value)
    {
        try
        {
            SheetArea(generation, view).AddSheetRow(page, entryId, definitionId, Text(label), Text(icon), Text(value));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetRows(int generation, int view, int page, int count, int requestedTop, int pressed,
        int hover, float* metrics4)
    {
        try
        {
            if (metrics4 == null) throw new ArgumentNullException(nameof(metrics4));
            SheetArea(generation, view).ShowSheetRows(page, count, requestedTop, pressed, hover)
                .CopyTo(new Span<float>(metrics4, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetRowSpan(int generation, int view, int page, double time, float* span)
    {
        try
        {
            if (span == null) throw new ArgumentNullException(nameof(span));
            *span = SheetArea(generation, view).BeginRowScroll(page, (float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetRowScroll(int generation, int view, int page, double time, double offset, byte* up, byte* down)
    {
        try
        {
            SheetArea(generation, view).SetRowScroll(page, (float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private sealed class SheetRowOwner(int definition, string resource)
    {
        internal readonly int Definition = definition;
        internal readonly string Resource = resource;
        internal DbId Button, Name, Value, Image;

        internal void Release()
        {
            if (SceneDb.Objects.Valid(Value)) TextObjects.Destroy(Value);
            if (SceneDb.Objects.Valid(Name)) TextObjects.Destroy(Name);
            if (SceneDb.Objects.Valid(Image)) DestroyModelObject(Image);
            if (SceneDb.Objects.Valid(Button)) DestroyModelObject(Button);
        }
    }

    private DbId _rowList, _rowScene, _rowCamera;
    private readonly List<SheetRowOwner> _sheetRows = new();
    private readonly SheetRail _rowRail = new();
    private int _rowHeight, _rowTop;
    private bool _rowsReady;

    // DbXform.Attach's MaxAttachSnap is 256. Reserve the list, page and
    // icon/text ancestry above and below a chain. The authored "next" dummy
    // is invariant across all eight clips on both installed row controls.
    private const int SheetRowChain = 256 - 4;

    private static DbId SheetRowLabel(DbId scene, DbId button, string hook, ReadOnlySpan<byte> value, int width, bool lost = false)
    {
        DbId text = TextObjects.Create(scene, 1);
        if (text.IsNull) throw new InvalidOperationException("CX refused the character row label.");
        try
        {
            const float unit = TextObjects.UnitPerPixel;
            bool number = hook == "value";
            int anchor = SheetPart(button, hook);
            TextSlots.AttachToPart(text, button, anchor, 1);
            if (TextSlots.SetPositionOffset(text, new(number ? -16 * unit : 0, 17 * unit, 0)) == 0 ||
                TextSlots.SetFont(text, "fnt_galahad14") < 0)
                throw new InvalidDataException($"Missing character row caption hook or font at {hook}.");
            TextSlots.SetMaxWidth(text, width * unit);
            TextSlots.SetMaxHeight(text, 34 * unit);
            TextSlots.SetAlignment(text, number ? .5f : 0);
            TextSlots.SetAlignmentVertical(text, .5f);
            TextSlots.SetTextWrapping(text, false);
            TextSlots.SetColorDefault(text, 1, lost ? .1f : 1, lost ? .1f : 1, 1);
            TextSlots.SetText(text, value);
            TextSlots.RefreshDisplay(text);
            DbAnim.ComposeFor(text);
            return text;
        }
        catch { TextObjects.Destroy(text); throw; }
    }

    internal void AddSheetRow(int page, int entry, int definition, string label, string icon, string value)
    {
        RequireSheetEntries(page);
        if (_sheetPlaced || entry != _sheetRows.Count || definition < 0 || string.IsNullOrWhiteSpace(label) ||
            (page == 1 ? string.IsNullOrWhiteSpace(value) : value.Length != 0) ||
            icon.Length > 16 || !System.Text.Ascii.IsValid(icon) || icon.Length > 0 && string.IsNullOrWhiteSpace(icon))
            throw new InvalidDataException($"Invalid or out-of-order character row {page}/{entry}.");

        AddSheetRowControl(_sheetScene, _rowList, _rowScene, _sheetRows, SheetRowChain, page, definition,
            PanelTextBytes(label), icon, PanelTextBytes(value), false);
    }

    private static void AddSheetRowControl(DbId scene, DbId list, DbId rowScene, List<SheetRowOwner> rows, int chain,
        int page, int definition, ReadOnlySpan<byte> label, string icon, ReadOnlySpan<byte> value, bool lost)
    {
        int entry = rows.Count;
        var row = new SheetRowOwner(definition, icon);
        try
        {
            string model = page == 1 ? "ctl_chr_btn_skil" : "ctl_chr_btn_feat";
            if (entry == 0)
            {
                // Attachment inherits the list's scene. Move only the row tree
                // into its own viewport, keeping the rail on the fixed page.
                row.Button = PartyControl(model, scene, list, "listitem");
                ObjectSlots.JoinScene(row.Button, Facade.ObjectShell(row.Button), rowScene, SceneDb.SceneFacade[rowScene.Index]);
            }
            else if (entry % chain == 0)
            {
                DbAnim.PartGetWorld(SheetPart(rows[^1].Button, "next"), out var position, out var rotation);
                row.Button = PartyControl(model, rowScene);
                MapPose(row.Button, position, rotation);
            }
            else row.Button = PartyControl(model, rowScene, rows[^1].Button, "next");
            SetScrollClip(row.Button, "uncheckedup");
            if (icon.Length != 0)
            {
                row.Image = PartyControl("gui_icon_1x1s", rowScene, row.Button, "icon");
                if (ObjectTex.Replace(row.Image, "gui_replace01", icon, kind: TexKind.Plain) != 1)
                    throw new InvalidDataException($"Missing CX character row image {icon}.");
            }
            row.Name = SheetRowLabel(rowScene, row.Button, "text", label, page == 1 ? 250 : 280);
            if (page == 1) row.Value = SheetRowLabel(rowScene, row.Button, "value", value, 33, lost);
            rows.Add(row);
        }
        catch { row.Release(); throw; }
    }

    private void PlaceSheetRows(int x, int y, int height)
    {
        _rowsReady = false;
        const float unit = TextObjects.UnitPerPixel;
        Vector3 top = PanelHook(_rowList, "top"), bottom = PanelHook(_rowList, "bottom");
        int h = height + (int)MathF.Round(top.Y / unit) - DetailFooterInset;
        int inset = (int)MathF.Round((top.Y - PanelHook(_rowList, "scrollmin").Y) / unit);
        if (h <= inset + DetailScrollInset)
        {
            _rowHeight = _rowTop = 0;
            ReleaseSheetDrag();
            _rowRail.Release();
            return;
        }
        if (h != _rowHeight)
        {
            SetSheetHookY(_rowList, "bottom", top.Y - h * unit);
            SetSheetHookY(_rowList, "scrollmax", top.Y - (h - DetailScrollInset) * unit);
            _rowHeight = h;
        }
        int width = (int)MathF.Round((top.X - bottom.X) / unit);
        if (width <= 0) throw new InvalidDataException("Invalid CX row viewport width.");
        int left = checked(x + (int)MathF.Round(bottom.X / unit));
        int lower = checked(y + height + (int)MathF.Round(top.Y / unit) - h);
        DbCamera.SetViewPort(_rowCamera, left, lower, width, h);
        HitFeed.Fold();
    }

    private void RequireRows(int page, bool visible)
    {
        RequireSheetEntries(page);
        if (!_sheetPlaced || page != _sheetPage || visible && (!_rowsReady || _rowHeight == 0) ||
            !SceneDb.Objects.Valid(_rowList) || SceneDb.ObjScene[_rowList.Index] != _sheetScene ||
            SceneDb.ObjAttachTo[_rowList.Index] != _sheetEntries ||
            SceneDb.ObjAttachPart[_rowList.Index] != SheetPart(_sheetEntries, "list") ||
            !SceneDb.Scenes.Valid(_rowScene) || !SceneDb.Cameras.Valid(_rowCamera) ||
            SceneDb.CamScene[_rowCamera.Index] != _rowScene)
            throw new InvalidOperationException("Missing or detached CX character list.");
    }

    private static (int Total, int Step) SheetRowExtent(DbId list, List<SheetRowOwner> rows)
    {
        if (rows.Count == 0) return (0, 0);
        HitFeed.Sync();
        const float unit = TextObjects.UnitPerPixel;
        DbId first = rows[0].Button, last = rows[^1].Button;
        float firstY = SceneDb.ObjWorld[first.Index].Translation.Y;
        float lastTop = SceneDb.HitObjBMax[last.Index].Y;
        int step = (int)MathF.Round((firstY - PanelHook(first, "next").Y) / unit);
        int total = (int)MathF.Round((PanelHook(list, "top").Y - lastTop) / unit) + step;
        if (step <= 0 || total < step || lastTop <= SceneDb.HitObjBMin[last.Index].Y)
            throw new InvalidDataException("Empty or inverted CX character row extent.");
        return (total, step);
    }

    internal Vector4 ShowSheetRows(int page, int count, int requestedTop, int pressed, int hover)
    {
        RequireRows(page, false);
        if (count != _sheetRows.Count || requestedTop < 0 || pressed < -1 || pressed >= count ||
            hover < -1 || hover >= count)
            throw new InvalidDataException("Invalid character list extent, press or hover.");
        SetSheetRowClips(_sheetRows, _sheetEntryId, pressed);
        var (total, step) = SheetRowExtent(_rowList, _sheetRows);
        int top = _rowHeight == 0 ? 0 : Math.Clamp(requestedTop, 0, Math.Max(0, total - _rowHeight));
        if (_rowHeight > 0 && (!_rowsReady || top != _rowTop))
        {
            Vector3 bottom = PanelHook(_rowList, "bottom");
            DbCamera.SetPosition(_rowCamera, new Vector3(bottom.X, bottom.Y - top * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_rowCamera.Index]);
        }
        _rowTop = top;
        _rowsReady = true;
        return new(total, top, step, _rowHeight);
    }

    private static void SetSheetRowClips(List<SheetRowOwner> rows, int selected, int pressed)
    {
        for (int i = 0; i < rows.Count; ++i)
        {
            // Checkbox rows use their up pose for both normal and hover.
            string clip = i == selected ? (i == pressed ? "checkeddown" : "checkedup")
                                        : (i == pressed ? "uncheckeddown" : "uncheckedup");
            DbId button = rows[i].Button;
            if (DbAnim.CurrentAnimation(button) != clip) SetScrollClip(button, clip);
        }
    }

    internal float BeginRowScroll(int page, float time)
    {
        RequireRows(page, true);
        return _rowRail.Begin(_sheetScene, _rowList, time);
    }

    internal void SetRowScroll(int page, float time, float offset, string up, string down)
    {
        RequireRows(page, true);
        _rowRail.Set(time, offset, up, down);
    }

    private Vector4 SheetRowBounds(int index)
    {
        RequireRows(_sheetPage, index != 16);
        if (index == 16)
        {
            Vector3 top = PanelHook(_rowList, "top"), bottom = PanelHook(_rowList, "bottom");
            const float unit = TextObjects.UnitPerPixel;
            return new(bottom.X / unit, -top.Y / unit, (top.X - bottom.X) / unit, _rowHeight);
        }
        if (index is >= 17 and <= 22) return _rowRail.Bounds(_rowList, index - 17);
        if ((uint)(index - 32) >= _sheetRows.Count) throw new ArgumentOutOfRangeException(nameof(index));
        HitFeed.Sync();
        int o = _sheetRows[index - 32].Button.Index;
        Vector4 box = SheetBox(SceneDb.HitObjBMin[o], SceneDb.HitObjBMax[o]);
        box.Y -= _rowTop;
        return box;
    }

    private int PickSheetRow(int x, int y, DbId hit, int part)
    {
        if (!_rowsReady || _rowHeight == 0) return -1;
        int rail = _rowRail.Pick(hit, part);
        if (rail >= 0) return 18 + rail;
        // DbCamera.PickSegment rejects hits outside this clipped viewport.
        DbId obj = CastPanel(_rowScene, _rowCamera, x, y, out _);
        if (obj.IsNull) return -1;
        for (int i = 0; i < _sheetRows.Count; ++i)
        {
            SheetRowOwner row = _sheetRows[i];
            if (obj == row.Button || obj == row.Name || obj == row.Value || obj == row.Image) return 32 + i;
        }
        throw new InvalidOperationException($"Unowned CX character list hit {obj}.");
    }

    private void RequestRowView()
    {
        RequireRows(_sheetPage, false);
        if (!_rowsReady) throw new InvalidOperationException("Character list was not published.");
        if (_rowHeight > 0 && _sheetRows.Count > 0) RequestGuiView(_rowScene, _rowCamera);
    }

    private void CheckRowImages(bool requireRecipe)
    {
        RequireRows(_sheetPage, false);
        for (int i = 0; i < _sheetRows.Count; ++i)
        {
            SheetRowOwner row = _sheetRows[i];
            DbId parent = i == 0 ? _rowList : i % SheetRowChain == 0 ? default : _sheetRows[i - 1].Button;
            if (!Attached(row.Button, parent) || !Attached(row.Name, row.Button) ||
                (_sheetPage == 1 && !Attached(row.Value, row.Button)) ||
                (row.Resource.Length != 0 && !Attached(row.Image, row.Button)))
                throw new InvalidOperationException($"Detached CX character row {i}.");
            if (!row.Image.IsNull) CheckSheetImage(row.Image, "icon", row.Resource, requireRecipe && _rowHeight > 0);
        }

        CheckSheetDrag(requireRecipe);

        bool Attached(DbId obj, DbId parent) => SceneDb.Objects.Valid(obj) &&
            SceneDb.ObjScene[obj.Index] == _rowScene && SceneDb.ObjAttachTo[obj.Index] == parent;
    }

    private object SheetRosterStats()
    {
        var (total, step) = SheetRowExtent(_rowList, _sheetRows);
        return new
        {
            list = _rowList.Value, parent = SceneDb.ObjAttachTo[_rowList.Index].Value,
            model = SceneDb.ObjModel[_rowList.Index]?.Name, scene = _rowScene.Value, camera = _rowCamera.Value,
            total, top = _rowTop, step, viewport = _rowHeight, scrollbar = _rowRail.Stats
        };
    }

    private object SheetRowStats(SheetRowOwner row, int entry)
    {
        TextDoc name = TextObjects.Of(row.Name)!;
        TextDoc? value = TextObjects.Of(row.Value);
        int part = row.Image.IsNull ? -1 : SheetPart(row.Image, "icon");
        return new
        {
            entry, definition = row.Definition, button = row.Button.Value,
            parent = SceneDb.ObjAttachTo[row.Button.Index].Value,
            model = SceneDb.ObjModel[row.Button.Index]?.Name, clip = DbAnim.CurrentAnimation(row.Button),
            name = PanelTextString(EditSelect.Joined(name)), nameText = row.Name.Value, nameVertices = name.QuadVerts,
            value = value == null ? "" : PanelTextString(EditSelect.Joined(value)),
            valueText = row.Value.Value, valueVertices = value?.QuadVerts ?? 0,
            image = row.Image.Value, imageModel = row.Image.IsNull ? "" : SceneDb.ObjModel[row.Image.Index]?.Name,
            icon = part < 0 ? "" : SheetImage(part), recipe = part < 0 ? -1 : SceneDb.PartRecipe[part]
        };
    }

    private void ReleaseSheetRows()
    {
        _rowsReady = false;
        ReleaseSheetDrag();
        _rowRail.Release();
        for (int i = _sheetRows.Count - 1; i >= 0; --i) _sheetRows[i].Release();
        _sheetRows.Clear();
        if (SceneDb.Cameras.Valid(_rowCamera)) DestroySceneCamera(_rowCamera);
        if (SceneDb.Scenes.Valid(_rowScene)) DestroyScene(_rowScene);
        if (SceneDb.Objects.Valid(_rowList)) DestroyModelObject(_rowList);
        _rowCamera = _rowScene = _rowList = default;
        _rowHeight = _rowTop = 0;
    }
}
