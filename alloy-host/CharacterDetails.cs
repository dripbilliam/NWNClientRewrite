using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SheetDetails(int generation, int view, byte* font, byte* payload, int length)
    {
        try
        {
            if (length < 0 || length > 0 && payload == null) throw new ArgumentException("Invalid character details bytes.");
            SheetArea(generation, view).AddSheetDetails(Text(font), new ReadOnlySpan<byte>(payload, length));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetDetailMetrics(int generation, int view, int page, int requestedTop, float* metrics4)
    {
        try
        {
            if (metrics4 == null) throw new ArgumentNullException(nameof(metrics4));
            SheetArea(generation, view).ScrollSheetDetails(page, requestedTop).CopyTo(new Span<float>(metrics4, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetDetailSpan(int generation, int view, int page, double time, float* span)
    {
        try
        {
            if (span == null) throw new ArgumentNullException(nameof(span));
            *span = SheetArea(generation, view).BeginDetailScroll(page, (float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetDetailScroll(int generation, int view, int page, double time, double offset, byte* up, byte* down)
    {
        try
        {
            SheetArea(generation, view).SetDetailScroll(page, (float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private const int DetailLinePixels = 20, DetailFooterInset = 11, DetailScrollInset = 14;
    private DbId _detailScene, _detailCamera, _detailList, _detailText;
    private DbId _detailBar, _detailUp, _detailDown;
    private int _detailHeight;

    private TextDoc DetailDocument => TextObjects.Of(_detailText) ??
        throw new InvalidOperationException("Missing CX character details document.");

    private void RequireDetails(int page, bool visible)
    {
        if (page != 0) RequireSheetEntries(page);
        DbId parent = page == 0 ? _sheetCharacter : _sheetEntries;
        if (!_sheetPlaced || _sheetPage != page || visible && _detailHeight == 0 ||
            !SceneDb.Objects.Valid(parent) || !SceneDb.Objects.Valid(_detailList) ||
            SceneDb.ObjScene[_detailList.Index] != _sheetScene || SceneDb.ObjAttachTo[_detailList.Index] != parent ||
            SceneDb.ObjAttachPart[_detailList.Index] != SheetPart(parent, page == 0 ? "list" : "description") ||
            !SceneDb.Scenes.Valid(_detailScene) || !SceneDb.Cameras.Valid(_detailCamera) ||
            SceneDb.CamScene[_detailCamera.Index] != _detailScene || !SceneDb.Objects.Valid(_detailText) ||
            SceneDb.ObjScene[_detailText.Index] != _detailScene || SceneDb.ObjAttachTo[_detailText.Index] != _detailList ||
            SceneDb.ObjAttachPart[_detailText.Index] != SheetPart(_detailList, "text0"))
            throw new InvalidOperationException("Missing or detached CX character details.");
    }

    internal void AddSheetDetails(string font, ReadOnlySpan<byte> payload)
    {
        if (_sheetPlaced || _sheetCharacter.IsNull || _sheetFields.Count != SheetFieldNames.Count ||
            !_detailList.IsNull || font is not (TextFonts.Default or TextFonts.DialogLarge) ||
            payload.IsEmpty || payload.Contains((byte)0))
            throw new InvalidDataException("Invalid or duplicate character details.");
        AddSheetDocument(_sheetCharacter, "list", "ctl_chrsht_lstbx", font, payload);
    }

    private void AddSheetDocument(DbId parent, string hook, string model, string font, ReadOnlySpan<byte> payload)
    {
        try
        {
            _detailList = PartyControl(model, _sheetScene, parent, hook);
            // The original list box supplies its corners and the rail hooks.
            // A separate GUI view clips the outer lines during pixel scrolling.
            (_detailScene, _detailCamera) = MapScene(model);
            _detailText = TextObjects.Create(_detailScene, -1);
            if (_detailText.IsNull || TextSlots.SetFont(_detailText, font) < 0)
                throw new InvalidDataException($"Missing CX character details font {font}.");
            AttachDetailCorners();
            TextSlots.SetAlignment(_detailText, 0);
            TextSlots.SetAlignmentVertical(_detailText, 0);
            TextSlots.SetColorDefault(_detailText, 1, 1, 1, 1);
            TextSlots.SetTextWrapping(_detailText, true);
            SetSheetDocument(payload);
        }
        catch { ReleaseSheetDetails(); throw; }
    }

    private void SetSheetDocument(ReadOnlySpan<byte> payload)
    {
        // Inline colour tokens contain raw RGB bytes in the game code page.
        TextSlots.SetText(_detailText, payload);
        TextDoc doc = DetailDocument;
        if (!EditSelect.Joined(doc).SequenceEqual(payload))
            throw new InvalidDataException("Incomplete CX character sheet text.");
        // The statistics list specifies an item height. Skill and feat help
        // use the original caption font's own metrics and wrapping.
        if (_sheetEntries.IsNull)
            for (int i = 0; i < doc.LineCount; i++)
                TextSlots.SetLinePixelHeight(_detailText, i, DetailLinePixels);
        TextSlots.RefreshDisplay(_detailText);
        TextSlots.ScrollToPixel(_detailText, 0);
        TextObjects.ShowAsManyLines(doc);
    }

    private void AttachDetailCorners()
    {
        if (TextSlots.AttachCornersToObjects(_detailText, _detailList, "text0", "text1") == 0 ||
            DetailDocument is not { MaxWidth: > 0, MaxHeight: > 0 })
            throw new InvalidDataException("Invalid CX character details corners.");
        DbAnim.ComposeFor(_detailText);
    }

    private void PlaceSheetDetails(int x, int y, int height)
    {
        const float unit = TextObjects.UnitPerPixel;
        Vector3 top = PanelHook(_detailList, "text0"), rail = PanelHook(_detailList, "scrollmin");
        int h = height + (int)MathF.Round(top.Y / unit) - DetailFooterInset;
        if (!_sheetEntries.IsNull) h = Math.Min(h, _descriptionHeight);
        int inset = _sheetEntries.IsNull ? DetailScrollInset : _descriptionInset;
        if (h <= (int)MathF.Round((top.Y - rail.Y) / unit) + inset)
        {
            _detailHeight = 0;
            ReleaseDetailScroll();
            return;
        }
        if (h != _detailHeight)
        {
            if (_sheetEntries.IsNull || h != (int)MathF.Round(DetailDocument.MaxHeight / unit))
            {
                float bottom = top.Y - h * unit;
                SetSheetHookY(_detailList, "text1", bottom);
                SetSheetHookY(_detailList, "scrollmax", bottom + inset * unit);
                AttachDetailCorners();
            }
            HitFeed.Fold();
            _detailHeight = h;
        }
        int width = (int)MathF.Round(DetailDocument.MaxWidth / unit);
        int left = checked(x + (int)MathF.Round(top.X / unit));
        int lower = checked(y + height + (int)MathF.Round(top.Y / unit) - h);
        DbCamera.SetViewPort(_detailCamera, left, lower, width, h);
        DbCamera.SetPosition(_detailCamera, new Vector3(top.X, PanelHook(_detailList, "text1").Y, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[_detailCamera.Index]);
    }

    private Vector4 DetailMetrics()
    {
        TextDoc doc = DetailDocument;
        float top = doc.SubLineScroll;
        for (int i = 0; i < doc.TopLine && i < doc.LineCount; ++i) top += doc.Lines[i].Height;
        const float unit = TextObjects.UnitPerPixel;
        return new(doc.TotalHeight / unit, top / unit, DetailLinePixels, _detailHeight);
    }

    internal Vector4 ScrollSheetDetails(int page, int requestedTop)
    {
        RequireDetails(page, false);
        if (requestedTop < 0) throw new ArgumentOutOfRangeException(nameof(requestedTop));
        TextDoc doc = DetailDocument;
        int end = Math.Max(0, (int)MathF.Round(doc.TotalHeight / TextObjects.UnitPerPixel) - _detailHeight);
        TextSlots.ScrollToPixel(_detailText, _detailHeight == 0 ? 0 : Math.Min(requestedTop, end));
        TextObjects.ShowAsManyLines(doc);
        return DetailMetrics();
    }

    internal Vector4 DetailBounds(int index)
    {
        RequireDetails(_sheetPage, true);
        HitFeed.Sync();
        (Vector3 lo, Vector3 hi) = index switch
        {
            9 => Bounds(_detailText),
            10 => (PanelHook(_detailList, "scrollmax"), PanelHook(_detailList, "scrollmin")),
            11 when !_detailUp.IsNull && !_detailDown.IsNull =>
                (Vector3.Min(SceneDb.HitObjBMin[_detailUp.Index], SceneDb.HitObjBMin[_detailDown.Index]),
                 Vector3.Max(SceneDb.HitObjBMax[_detailUp.Index], SceneDb.HitObjBMax[_detailDown.Index])),
            12 when !_detailBar.IsNull => ThumbBounds(_detailBar),
            13 when !_detailUp.IsNull => Bounds(_detailUp),
            14 when !_detailDown.IsNull => Bounds(_detailDown),
            15 when !_detailBar.IsNull => (PanelHook(_detailBar, "max"), PanelHook(_detailBar, "min")),
            _ => throw new InvalidDataException($"Missing CX character details control {index}.")
        };
        var rect = new Vector4(lo.X, -hi.Y, hi.X - lo.X, hi.Y - lo.Y) / TextObjects.UnitPerPixel;
        if (!float.IsFinite(rect.LengthSquared()) || rect.W <= 0 || rect.Z <= 0 && index is not (10 or 15))
            throw new InvalidDataException($"Empty CX character details bounds {index}: {rect}.");
        return rect;

        static (Vector3, Vector3) Bounds(DbId id) => (SceneDb.HitObjBMin[id.Index], SceneDb.HitObjBMax[id.Index]);
    }

    internal float BeginDetailScroll(int page, float time)
    {
        RequireDetails(page, true);
        if (!float.IsFinite(time) || time < 0) throw new InvalidDataException("Invalid character details rail size.");
        try
        {
            bool admitting = _detailUp.IsNull || _detailDown.IsNull;
            if (_detailBar.IsNull) _detailBar = PartyControl("scrollbar_simple", _sheetScene, _detailList, "scrollmin");
            SetScrollClip(_detailBar, "size", time);
            if (_detailUp.IsNull) _detailUp = PartyControl("pb_scrl_up", _sheetScene, _detailBar, "up");
            if (_detailDown.IsNull) _detailDown = PartyControl("pb_scrl_down", _sheetScene, _detailBar, "down");
            DbAnim.ComposeFor(_detailUp);
            DbAnim.ComposeFor(_detailDown);
            if (admitting) HitFeed.Fold();
            return DetailBounds(15).W;
        }
        catch { ReleaseDetailScroll(); throw; }
    }

    internal void SetDetailScroll(int page, float time, float offset, string up, string down)
    {
        RequireDetails(page, true);
        if (!SceneDb.Objects.Valid(_detailBar) || !SceneDb.Objects.Valid(_detailUp) ||
            !SceneDb.Objects.Valid(_detailDown) || !float.IsFinite(offset) || offset < 0 || offset > DetailBounds(15).W ||
            up is not ("up" or "down") || down is not ("up" or "down"))
            throw new InvalidDataException("Invalid character details scrollbar input.");
        SetScrollClip(_detailBar, "thumbsize", time);
        SetScrollClip(_detailUp, up);
        SetScrollClip(_detailDown, down);
        SetScrollOffset(_detailBar, offset);
    }

    private int PickSheetDetails(int x, int y, DbId hit, int part)
    {
        if (_detailHeight == 0) return -1;
        if (!hit.IsNull)
        {
            if (hit == _detailUp) return 13;
            if (hit == _detailDown) return 14;
            if (hit == _detailBar)
            {
                if ((uint)part >= SceneDb.MaxParts || SceneDb.PartObj[part] != hit)
                    throw new InvalidOperationException("Missing CX character details scrollbar hit part.");
                return SceneDb.PartParent[part] == ScrollPart(_detailBar, "thumb") ? 12 : 11;
            }
        }
        return CastPanel(_detailScene, _detailCamera, x, y, out _) == _detailText ? 9 : -1;
    }

    private object? SheetDetailStats()
    {
        if (_detailList.IsNull) return null;
        TextDoc doc = DetailDocument;
        Vector4 metrics = DetailMetrics();
        ReadOnlySpan<byte> bytes = EditSelect.Joined(doc);
        return new
        {
            list = _detailList.Value, parent = SceneDb.ObjAttachTo[_detailList.Index].Value,
            model = SceneDb.ObjModel[_detailList.Index]?.Name, text = _detailText.Value,
            scene = _detailScene.Value, camera = _detailCamera.Value,
            font = doc.Font?.Name, inputBytes = bytes.Length, payload = Convert.ToBase64String(bytes),
            lines = doc.LineCount, visibleLines = doc.VisibleLines, vertices = doc.QuadVerts,
            total = metrics.X, top = metrics.Y, step = metrics.Z, viewport = metrics.W,
            scrollbar = _detailBar.IsNull ? null : new
            {
                bar = _detailBar.Value, parent = SceneDb.ObjAttachTo[_detailBar.Index].Value,
                thumbPart = ScrollPart(_detailBar, "thumb"), up = _detailUp.Value, down = _detailDown.Value,
                upClip = DbAnim.CurrentAnimation(_detailUp), downClip = DbAnim.CurrentAnimation(_detailDown)
            }
        };
    }

    private void ReleaseDetailScroll()
    {
        if (SceneDb.Objects.Valid(_detailDown)) DestroyModelObject(_detailDown);
        if (SceneDb.Objects.Valid(_detailUp)) DestroyModelObject(_detailUp);
        if (SceneDb.Objects.Valid(_detailBar)) DestroyModelObject(_detailBar);
        _detailBar = _detailUp = _detailDown = default;
    }

    private void ReleaseSheetDetails()
    {
        ReleaseDetailScroll();
        if (SceneDb.Objects.Valid(_detailText)) TextObjects.Destroy(_detailText);
        if (SceneDb.Cameras.Valid(_detailCamera)) DestroySceneCamera(_detailCamera);
        if (SceneDb.Scenes.Valid(_detailScene)) DestroyScene(_detailScene);
        if (SceneDb.Objects.Valid(_detailList)) DestroyModelObject(_detailList);
        _detailScene = _detailCamera = _detailText = _detailList = default;
        _detailHeight = 0;
    }
}
