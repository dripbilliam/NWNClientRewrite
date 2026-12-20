using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea ExamineArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation)
            throw new InvalidOperationException("Stale Examine area.");
        if (view.HasValue) area.RequireExamine(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineOpen(int generation, int view, long owner, long target, int revision, int form)
    {
        try
        {
            ExamineArea(generation).OpenExamine(view, owner, target, revision, form);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = ExamineArea(generation, view).ExamineRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineLabel(int generation, int view, int slot, byte* bytes, int count)
    {
        try
        {
            if (count < 0 || bytes == null && count != 0) throw new InvalidDataException("Invalid Examine text.");
            ExamineArea(generation, view).SetExamineLabel(slot, new ReadOnlySpan<byte>(bytes, count));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineImage(int generation, int view, byte* model, byte** names, int count, int* rows, int rowCount)
    {
        try
        {
            if (count is < 1 or > 6 || names == null || rowCount != 0 && (rows == null || rowCount != count * PltColors.Layers))
                throw new InvalidDataException("Invalid Examine layers.");
            string[] layers = new string[count];
            for (int i = 0; i < count; ++i) layers[i] = Text(names[i]);
            ExamineArea(generation, view).SetExamineImage(Text(model), layers, new ReadOnlySpan<int>(rows, rowCount));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineWindow(int generation, int view, int x, int y, int pressed, int hover, int identify)
    {
        try
        {
            ExamineArea(generation, view).PlaceExamine(x, y, pressed, hover, identify);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            ExamineArea(generation, view).ExamineBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExaminePick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var area = ExamineArea(generation, view);
            *hit = area.CameraPresented && _window?.Aligned == true ? area.PickExamine(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineMetrics(int generation, int view, int top, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            ExamineArea(generation, view).ScrollExamine(top).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineSpan(int generation, int view, double time, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = ExamineArea(generation, view).BeginExamineScroll((float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineScroll(int generation, int view, double time, double offset, byte* up, byte* down)
    {
        try
        {
            ExamineArea(generation, view).SetExamineScroll((float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int ExamineClose(int generation, int view)
    {
        try
        {
            ExamineArea(generation, view).ReleaseExamine();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The client supplies which original GUI was requested. No synthetic
    // X or Identify control exists in CSpellInfoPanel's three-child form.
    private enum ExamineForm { Basic, Item, Information }
    private ExamineForm _examForm;
    private bool _examItem => _examForm == ExamineForm.Item;
    private bool ExamInformation => _examForm == ExamineForm.Information;
    private int FirstExamButton => ExamInformation ? 1 : 0;
    private int LastExamButton => _examItem ? 2 : 1;
    private static readonly string[] ExamineTags = ["XButton", "CloseButton", "IdentifyButton", "Name", "Description"];
    private string ExamineTag(int slot) => ExamInformation && slot == 3 ? "Title" :
        ExamInformation && slot == 4 ? "EditBox" : ExamineTags[slot];
    private readonly DbId[] _examControls = new DbId[5], _examLabels = new DbId[5];
    private readonly int[] _examRefs = new int[5];
    private readonly SheetRail _examRail = new();
    private DbId _examScene, _examCamera, _examPanel, _examImage, _examTextScene, _examTextCamera;
    private Vector4 _examExtent;
    private int _examView = -1, _examRevision, _examIdentify, _examPresents;
    private long _examOwner, _examTarget;
    private bool _examPlaced;
    private int? _examIssued;
    private DbId ExamList => _examControls[4];
    private DbId ExamBody => _examLabels[4];
    private TextDoc ExamDocument => TextObjects.Of(ExamBody) ?? throw new InvalidOperationException("Missing Examine document.");

    internal void RequireExamine(int view)
    {
        if (view != _examView || !HasPlayerPanel(_examOwner) || !SceneDb.Scenes.Valid(_examScene) ||
            !SceneDb.Scenes.Valid(_examTextScene) || !SceneDb.Cameras.Valid(_examCamera) ||
            !SceneDb.Cameras.Valid(_examTextCamera) || SceneDb.CamScene[_examCamera.Index] != _examScene ||
            SceneDb.CamScene[_examTextCamera.Index] != _examTextScene || !SceneDb.Objects.Valid(_examPanel) ||
            SceneDb.ObjScene[_examPanel.Index] != _examScene)
            throw new InvalidOperationException("Stale Examine window.");
        for (int i = FirstExamButton; i < 5; ++i)
        {
            if (i == 2 && !_examItem) continue;
            if (i != 3) RequireChild(_examControls[i], _examPanel, _examScene);
            if (i != 0) RequireChild(_examLabels[i], i == 3 ? _examPanel : _examControls[i], i == 4 ? _examTextScene : _examScene);
        }
        if (!_examImage.IsNull) RequireChild(_examImage, _examPanel, _examScene);

        static void RequireChild(DbId child, DbId parent, DbId scene)
        {
            if (!SceneDb.Objects.Valid(child) || SceneDb.ObjScene[child.Index] != scene || SceneDb.ObjAttachTo[child.Index] != parent)
                throw new InvalidOperationException("Detached Examine object.");
        }
    }

    internal void OpenExamine(int view, long owner, long target, int revision, int form)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!Enum.IsDefined((ExamineForm)form) || view < 0 || view <= _examView || target is < 0 or > uint.MaxValue || revision < 0 ||
            !HasPlayerPanel(owner) || !GuiPass.Capturing)
            throw new InvalidOperationException("Invalid Examine admission.");
        ReleaseExamine();
        _examOwner = owner;
        _examTarget = target;
        _examRevision = revision;
        _examView = view;
        _examForm = (ExamineForm)form;
        try
        {
            GffStruct root = JournalGui(ExamInformation ? "cg_spellinfo" : _examItem ? "examine_item" : "examine_basic");
            string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
            if (root.Get("Obj_Type")?.Integer != 3) throw new InvalidDataException("Invalid Examine GUI root.");
            var controls = JournalChildren(root);
            (_examScene, _examCamera) = MapScene(model.ToUpperInvariant());
            _examPanel = PartyControl(model, _examScene);
            for (int slot = FirstExamButton; slot < 5; slot++)
            {
                if (slot == 2 && !_examItem) continue;
                if (!controls.TryGetValue(ExamineTag(slot), out var source) ||
                    !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                    source.Get("Obj_Type")?.Integer != (slot switch { 0 => 1, 3 => 5, 4 => 8, _ => 9 }))
                    throw new InvalidDataException($"Invalid Examine control {ExamineTag(slot)}.");
                DbId control = _examPanel;
                if (slot != 3)
                {
                    string name = JournalName(source, "Obj_ResRef");
                    control = _examControls[slot] = PartyControl(name, _examScene);
                    int hook = JournalAnchor(_examPanel, JournalName(source, "Obj_Parent_Hook"));
                    ObjectSlots.AttachAt(control, Facade.ObjectShell(control), _examPanel, hook, SceneDb.AttachTranslate);
                    PvpOffset(control, source, "Obj_");
                    if (slot < 3) SetScrollClip(control, "up");
                    else (_examTextScene, _examTextCamera) = MapScene(name);
                }
                if (slot != 0) CreateExamineLabel(slot, source, control);
            }
            HitFeed.Fold();
            Vector4 box = SheetBox(SceneDb.HitObjBMin[_examPanel.Index], SceneDb.HitObjBMax[_examPanel.Index]);
            _examExtent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
            if (_examExtent.Z <= 0 || _examExtent.W <= 0) throw new InvalidDataException("Empty Examine panel.");
            RequireExamine(view);
        }
        catch { ReleaseExamine(); throw; }
    }

    private void CreateExamineLabel(int slot, GffStruct source, DbId parent)
    {
        if (source.Get("Obj_Caption")?.Struct is not { } caption ||
            caption.Get("Obj_StrRef")?.Integer is not long reference || slot < 3 && (reference < 0 || reference > int.MaxValue))
            throw new InvalidDataException($"Invalid Examine label {slot}.");
        _examRefs[slot] = slot < 3 ? (int)reference : -1;
        bool body = slot == 4;
        DbId label = _examLabels[slot] = TextObjects.Create(body ? _examTextScene : _examScene, body ? -1 : 1);
        if (label.IsNull || TextSlots.SetFont(label, JournalName(caption, "AurString_Font")) < 0)
            throw new InvalidDataException($"Missing Examine font {slot}.");
        if (slot == 3)
        {
            TextSlots.AttachToPart(label, parent, JournalAnchor(parent, JournalName(source, "Obj_Parent_Hook")), 1);
            PvpOffset(label, source, "Obj_Label_");
            float width = JournalNumber(source, "Obj_Label_Width");
            if (!ExamInformation)
            {
                // Only the two stock Examine forms extend the title up to X.
                HitFeed.Fold();
                width = Math.Max(width, SceneDb.HitObjBMin[_examControls[0].Index].X - SceneDb.ObjPos[label.Index].X - 8 * TextObjects.UnitPerPixel);
            }
            TextSlots.SetMaxWidth(label, width);
            TextSlots.SetMaxHeight(label, JournalNumber(source, "Obj_Label_Height"));
        }
        else if (TextSlots.AttachCornersToObjects(label, parent, "text0", "text1") == 0)
            throw new InvalidDataException($"Invalid Examine corners {slot}.");
        if (TextObjects.Of(label) is not { MaxWidth: > 0, MaxHeight: > 0 })
            throw new InvalidDataException($"Empty Examine label bounds {slot}.");
        TextSlots.SetAlignment(label, JournalNumber(caption, "AurString_AlignH"));
        TextSlots.SetAlignmentVertical(label, JournalNumber(caption, "AurString_AlignV"));
        TextSlots.SetTextWrapping(label, body);
        TextSlots.SetColorDefault(label, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
            JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
        DbAnim.ComposeFor(label);
    }

    internal int ExamineRef(int slot)
    {
        if (slot != 1 && !(slot == 2 && _examItem)) throw new ArgumentOutOfRangeException(nameof(slot));
        return _examRefs[slot];
    }

    internal void SetExamineLabel(int slot, ReadOnlySpan<byte> bytes)
    {
        if (slot is < 1 or > 4 || slot == 2 && !_examItem || slot < 3 && bytes.IsEmpty || bytes.Contains((byte)0))
            throw new InvalidDataException("Invalid Examine text.");
        DbId label = _examLabels[slot];
        var doc = TextObjects.Of(label)!;
        TextSlots.SetText(label, bytes);
        if (!EditSelect.Joined(doc).SequenceEqual(bytes)) throw new InvalidDataException($"Incomplete Examine label {slot}.");
        TextSlots.RefreshDisplay(label);
        if (slot == 4) TextObjects.ShowAsManyLines(doc);
        DbAnim.ComposeFor(label);
    }

    internal void SetExamineImage(string model, string[] names, ReadOnlySpan<int> rows)
    {
        if (!_examImage.IsNull || model.Length is < 1 or > 16 ||
            names.Any(name => string.IsNullOrWhiteSpace(name) || name.Length > 16))
            throw new InvalidDataException("Invalid Examine image.");
        foreach (int row in rows)
            if ((uint)row >= PltPalettes.Height) throw new InvalidDataException("Invalid Examine palette.");
        _examImage = PartyControl(model, _examScene, _examPanel, "icon");
        for (int i = 0; i < names.Length; ++i)
        {
            var palette = rows.IsEmpty ? default : rows.Slice(i * PltColors.Layers, PltColors.Layers);
            if (ObjectTex.Replace(_examImage, $"gui_replace{i + 1:00}", names[i], rows: palette,
                    kind: rows.IsEmpty ? TexKind.Plain : TexKind.Plt) <= 0)
                throw new InvalidDataException($"Missing Examine image layer {i + 1} on {model}.");
        }
    }

    internal void PlaceExamine(int x, int y, int pressed, int hover, int identify)
    {
        bool ButtonOrNone(int slot) => slot == -1 || slot >= FirstExamButton && slot <= LastExamButton;
        if (!ButtonOrNone(pressed) || !ButtonOrNone(hover) || identify is < 0 or > 2 || !_examItem && identify != 0)
            throw new InvalidDataException("Invalid Examine window input.");
        if (!_examPlaced || x != SceneDb.CamViewX[_examCamera.Index] || y != SceneDb.CamViewY[_examCamera.Index])
        {
            const float unit = TextObjects.UnitPerPixel;
            DbCamera.SetViewPort(_examCamera, x, y, (int)_examExtent.Z, (int)_examExtent.W);
            DbCamera.SetPosition(_examCamera, new(_examExtent.X * unit, -(_examExtent.Y + _examExtent.W) * unit, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_examCamera.Index]);
            // The second native viewport clips partially scrolled lines at the model's text hooks.
            Vector3 a = PanelHook(ExamList, "text0"), b = PanelHook(ExamList, "text1");
            DbCamera.SetViewPort(_examTextCamera, x + (int)MathF.Round(a.X / unit - _examExtent.X),
                y + (int)MathF.Round(b.Y / unit + _examExtent.Y + _examExtent.W),
                (int)MathF.Round(ExamDocument.MaxWidth / unit), (int)MathF.Round(ExamDocument.MaxHeight / unit));
            DbCamera.SetPosition(_examTextCamera, new(a.X, b.Y, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_examTextCamera.Index]);
            _examPresents = 0;
            _examIssued = null;
        }
        if (_examItem && (!_examPlaced || identify != _examIdentify))
        {
            foreach (DbId id in new[] { _examControls[2], _examLabels[2] })
            {
                SceneDb.ObjVisible[id.Index] = identify != 0;
                SceneDb.Touch(id, Dirty.Visible);
            }
        }
        _examIdentify = identify;
        for (int slot = FirstExamButton; slot <= LastExamButton; slot++)
            SetScrollClip(_examControls[slot], slot == 2 && identify != 2 ? "disabled" :
                pressed == slot ? "down" : slot > 0 && hover == slot ? "hilite" : "up");
        if (!_examPlaced) HitFeed.Fold();
        _examPlaced = true;
    }

    private int ExamineHeight => (int)MathF.Round(ExamDocument.MaxHeight / TextObjects.UnitPerPixel);

    internal Vector4 ScrollExamine(int top)
    {
        if (!_examPlaced) throw new InvalidOperationException("Examine is not placed.");
        return ScrollDocument(ExamBody, ExamDocument, top, 14, ExamineHeight);
    }

    internal float BeginExamineScroll(float time)
    {
        if (!_examPlaced) throw new InvalidOperationException("Examine is not placed.");
        return _examRail.Begin(_examScene, ExamList, time);
    }

    internal void SetExamineScroll(float time, float offset, string up, string down)
        => _examRail.Set(time, offset, up, down);

    internal Vector4 ExamineBounds(int slot)
    {
        if (slot == 6) return new(0, 0, _examExtent.Z, _examExtent.W);
        Vector4 rect;
        if (slot is >= 10 and <= 15)
            rect = _examRail.Bounds(ExamList, slot - 10);
        else if (slot is 3 or 9)
        {
            DbId text = slot == 3 ? _examLabels[3] : ExamBody;
            var doc = TextObjects.Of(text)!;
            Vector3 pos = SceneDb.ObjPos[text.Index];
            rect = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        }
        else
        {
            if (slot < FirstExamButton || slot > LastExamButton) throw new ArgumentOutOfRangeException(nameof(slot));
            HitFeed.Sync();
            int index = _examControls[slot].Index;
            rect = SheetBox(SceneDb.HitObjBMin[index], SceneDb.HitObjBMax[index]);
        }
        rect.X -= _examExtent.X;
        rect.Y -= _examExtent.Y;
        return rect;
    }

    internal int PickExamine(int x, int y)
    {
        if (!_examPlaced || _examPresents == 0) return -1;
        DbId hit = CastPanel(_examScene, _examCamera, x, y, out int part);
        int rail = _examRail.Pick(hit, part);
        if (rail >= 0) return 11 + rail;
        if (CastPanel(_examTextScene, _examTextCamera, x, y, out _) == ExamBody) return 9;
        if (hit.IsNull) return -1;
        if (hit == _examPanel || hit == _examImage || hit == ExamList) return 6;
        int slot = Array.IndexOf(_examLabels, hit);
        if (slot < 0) slot = Array.IndexOf(_examControls, hit);
        return slot == 2 && _examIdentify == 0 ? 6 : slot;
    }

    private void RequestExamineView()
    {
        if (!_examPlaced) return;
        RequireExamine(_examView);
        RequestGuiView(_examScene, _examCamera);
        RequestGuiView(_examTextScene, _examTextCamera);
    }

    internal object? ExamineStats
    {
        get
        {
            if (_examScene.IsNull) return null;
            var doc = ExamDocument;
            Vector4 metrics = DocumentMetrics(doc, 14, ExamineHeight);
            int count = LastExamButton - FirstExamButton + 1;
            TexId imageTexture = default;
            int imageRecipe = _examPresents > 0 && !_examImage.IsNull
                ? ResidentPanelRecipe(_examImage, out imageTexture) : -1;
            int Recipe(DbId id) => _examPresents > 0 ? ResidentPanelRecipe(id) : -1;
            string Caption(DbId id) => PanelTextString(EditSelect.Joined(TextObjects.Of(id)!));
            return new
            {
                owner = _examOwner, target = _examTarget, view = _examView, revision = _examRevision,
                item = _examItem, information = ExamInformation, identify = _examIdentify,
                panel = _examPanel.Value, recipe = Recipe(_examPanel), model = SceneDb.ObjModel[_examPanel.Index]?.Name,
                listModel = SceneDb.ObjModel[ExamList.Index]?.Name,
                scene = _examScene.Value, camera = _examCamera.Value, x = SceneDb.CamViewX[_examCamera.Index], y = SceneDb.CamViewY[_examCamera.Index],
                textScene = _examTextScene.Value, textCamera = _examTextCamera.Value, list = ExamList.Value,
                body = ExamBody.Value, lines = doc.LineCount, vertices = doc.QuadVerts,
                visible = doc.VisibleLines, top = metrics.Y, viewport = metrics.W, total = metrics.X, rail = _examRail.Stats,
                payload = Convert.ToBase64String(EditSelect.Joined(doc)), title = Caption(_examLabels[3]),
                presents = _examPresents, issued = _examIssued,
                image = _examImage.IsNull ? null : new { id = _examImage.Value, model = SceneDb.ObjModel[_examImage.Index]?.Name,
                    recipe = imageRecipe, parent = SceneDb.ObjAttachTo[_examImage.Index].Value,
                    resref = imageTexture.IsNull ? null : TexRegistry.ResrefOf(imageTexture) },
                buttons = Enumerable.Range(FirstExamButton, count).Select(slot =>
                {
                    DbId button = _examControls[slot];
                    return new { slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                        model = SceneDb.ObjModel[button.Index]?.Name, recipe = Recipe(button), clip = DbAnim.CurrentAnimation(button) };
                }).ToArray(),
                labels = Enumerable.Range(1, 3).Where(slot => slot != 2 || _examItem).Select(slot =>
                {
                    DbId text = _examLabels[slot];
                    return new { slot, text = text.Value, caption = Caption(text), vertices = TextObjects.Of(text)!.QuadVerts };
                }).ToArray()
            };
        }
    }

    internal void ReleaseExamine()
    {
        _examPlaced = false;
        _examRail.Release();
        foreach (DbId text in _examLabels)
            if (SceneDb.Objects.Valid(text)) TextObjects.Destroy(text);
        if (SceneDb.Objects.Valid(_examImage)) DestroyModelObject(_examImage);
        foreach (DbId part in _examControls)
            if (SceneDb.Objects.Valid(part)) DestroyModelObject(part);
        if (SceneDb.Objects.Valid(_examPanel)) DestroyModelObject(_examPanel);
        if (SceneDb.Cameras.Valid(_examTextCamera)) DestroySceneCamera(_examTextCamera);
        if (SceneDb.Scenes.Valid(_examTextScene)) DestroyScene(_examTextScene);
        if (SceneDb.Cameras.Valid(_examCamera)) DestroySceneCamera(_examCamera);
        if (SceneDb.Scenes.Valid(_examScene)) DestroyScene(_examScene);
        Array.Clear(_examLabels);
        Array.Clear(_examControls);
        Array.Clear(_examRefs);
        _examScene = _examCamera = _examPanel = _examImage = _examTextScene = _examTextCamera = default;
        _examPresents = _examIdentify = 0;
        _examIssued = null;
        _examOwner = _examTarget = -1;
        _examRevision = -1;
        _examForm = default;
        // Retain the publication counter to reject late messages after close.
    }
}
