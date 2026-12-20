using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea NoteOwner(int generation, int view, int serial)
    {
        var area = MapArea(generation, view);
        area.RequireNote(serial);
        return area;
    }

    private static bool NoteFlag(int value) => value switch
    {
        0 => false, 1 => true, _ => throw new InvalidDataException("Expected a map note flag.")
    };

    [UnmanagedCallersOnly]
    public static int NotePanel(int generation, int view, int serial, byte* model)
    {
        try
        {
            var area = MapArea(generation, view);
            area.OpenNote(serial, Text(model));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteControl(int generation, int view, int serial, byte* tag, byte* model, double x, double y, double z, double width, double height, byte* font, byte* label, double align_h, double align_v, double red, double green, double blue, double alpha)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            area.AddNoteControl(Text(tag), Text(model), new((float)x, (float)y, (float)z), new((float)width, (float)height), Text(font), Text(label), new((float)align_h, (float)align_v), new((float)red, (float)green, (float)blue, (float)alpha));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteView(int generation, int view, int serial, int x, int y, int editable, int focus, byte* notice)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            area.PlaceNote(x, y, NoteFlag(editable), NoteFlag(focus), Text(notice));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteClip(int generation, int view, int serial, byte* tag, byte* clip)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            area.SetNoteClip(Text(tag), Text(clip));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteBounds(int generation, int view, int serial, byte* tag, float* outcome)
    {
        try
        {
            if (outcome == null) throw new ArgumentNullException(nameof(outcome));
            var area = NoteOwner(generation, view, serial);
            area.NoteBounds(Text(tag)).CopyTo(new Span<float>(outcome, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteHit(int generation, int view, int serial, int x, int y, byte* outcome, int capacity)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            Write(outcome, capacity, area.CameraPresented && _window?.Aligned == true ? area.PickNote(x, y) : "");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteInput(int generation, int view, int serial, byte* action, byte* text, int value, int extend)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            area.EditNote(Text(action), Text(text), value, NoteFlag(extend));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NotePointer(int generation, int view, int serial, int x, int y, byte* mode)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            area.NotePointer(x, y, Text(mode));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteText(int generation, int view, int serial, int selected, byte* outcome, int capacity, int* length)
    {
        try
        {
            if (length == null) throw new ArgumentNullException(nameof(length));
            var area = NoteOwner(generation, view, serial);
            var result = area.NoteContent(NoteFlag(selected));
            *length = checked(Encoding.UTF8.GetByteCount(result) + 1);
            if (outcome != null)
            {
                if (capacity < *length) throw new InvalidOperationException("Map note grew during read.");
                Write(outcome, capacity, result);
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteMetrics(int generation, int view, int serial, float* outcome)
    {
        try
        {
            if (outcome == null) throw new ArgumentNullException(nameof(outcome));
            var area = NoteOwner(generation, view, serial);
            area.NoteMetrics().CopyTo(new Span<float>(outcome, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteScrollSpan(int generation, int view, int serial, double time, float* outcome)
    {
        try
        {
            if (outcome == null) throw new ArgumentNullException(nameof(outcome));
            var area = NoteOwner(generation, view, serial);
            *outcome = area.BeginNoteScroll((float)time);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteScroll(int generation, int view, int serial, double time, double offset, byte* up, byte* down)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            area.SetNoteScroll((float)time, (float)offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NoteClose(int generation, int view, int serial)
    {
        try
        {
            var area = NoteOwner(generation, view, serial);
            area.ReleaseMapNote();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The GUI resource supplies control identities, positions and captions.
    // The only editable buffer is the CX StringGob in this modal's scene.
    private DbId _noteScene, _noteCamera, _noteFrame, _noteWarning;
    private DbId _noteBar, _noteUp, _noteDown;
    private readonly Dictionary<string, (DbId Body, DbId Text)> _noteControls = new();
    private int _noteSerial = -1, _noteView = -1;
    private bool _noteEditable, _noteFocus, _noteDrag, _notePlaced;
    private string _noteNotice = "";
    private DbId NoteEdit => _noteControls["pintextedit"].Text;
    private TextDoc NoteDoc => TextObjects.Of(NoteEdit) ?? throw new InvalidOperationException("Missing CX map note document.");

    internal object? NoteStats => !_notePlaced ? null : new
    {
        scene = _noteScene.Value, camera = _noteCamera.Value, view = _noteView, serial = _noteSerial,
        edit = NoteEdit.Value, focus = _noteFocus, editable = _noteEditable, caret = EditSelect.CaretAt(NoteDoc),
        anchor = NoteDoc.SelAnchor, length = EditSelect.Total(NoteDoc), lines = NoteDoc.LineCount,
        top = NoteDoc.TopLine, scroll = _noteBar.Value, notice = _noteWarning.Value,
        labels = _noteControls.ToDictionary(pair => pair.Key, pair => TextObjects.Of(pair.Value.Text)?.QuadVerts),
        buttons = _noteControls.Where(p => p.Key.EndsWith("button", StringComparison.Ordinal))
            .ToDictionary(p => p.Key, p => SceneDb.ObjVisible[p.Value.Body.Index] ? DbAnim.CurrentAnimation(p.Value.Body) : ""),
        issued = _tipScene.IsNull ? (int?)DbGui.LastIssued : null
    };

    internal void RequireNote(int serial)
    {
        RequireMap(_noteView);
        if (serial != _noteSerial || !SceneDb.Scenes.Valid(_noteScene) || !SceneDb.Cameras.Valid(_noteCamera) ||
            SceneDb.CamScene[_noteCamera.Index] != _noteScene || !SceneDb.Objects.Valid(_noteFrame) ||
            SceneDb.ObjScene[_noteFrame.Index] != _noteScene)
            throw new InvalidOperationException("Stale map note editor.");
    }

    internal void OpenNote(int serial, string model)
    {
        RequireMap(_mapView);
        if (serial < 0 || _noteView == _mapView && serial <= _noteSerial || model.Length is 0 or > 16)
            throw new InvalidOperationException("Invalid or stale map note admission.");
        ReleaseMapNote();
        try
        {
            _noteView = _mapView;
            _noteSerial = serial;
            (_noteScene, _noteCamera) = MapScene(model);
            _noteFrame = PartyControl(model, _noteScene);
            RequireNote(serial);
        }
        catch { ReleaseMapNote(); throw; }
    }

    private DbId NoteLabel(string font, Vector2 alignment, Vector4 color, bool multiline)
    {
        DbId text = TextObjects.Create(_noteScene, multiline ? -1 : 1);
        if (text.IsNull) throw new InvalidOperationException("CX refused a map note caption.");
        try
        {
            if (TextSlots.SetFont(text, font) < 0)
                throw new InvalidDataException($"Missing map note font {font}.");
            TextSlots.SetAlignment(text, alignment.X);
            TextSlots.SetAlignmentVertical(text, alignment.Y);
            TextSlots.SetColorDefault(text, color.X, color.Y, color.Z, color.W);
            return text;
        }
        catch { TextObjects.Destroy(text); throw; }
    }

    internal void AddNoteControl(string tag, string model, Vector3 position, Vector2 size,
        string font, string label, Vector2 alignment, Vector4 color)
    {
        if (_notePlaced || _noteControls.ContainsKey(tag) ||
            tag is not ("pintextedit" or "title" or "okbutton" or "cancelbutton" or "deletebutton") ||
            !float.IsFinite(position.LengthSquared() + size.LengthSquared() + alignment.LengthSquared() + color.LengthSquared()) ||
            (tag == "title" ? size.X <= 0 || size.Y <= 0 || !_noteControls.ContainsKey("pintextedit") : model.Length is 0 or > 16))
            throw new InvalidDataException($"Invalid or repeated map note control {tag}.");
        var text = NoteLabel(font, alignment, color, tag == "pintextedit");
        DbId body = default;
        try
        {
            if (tag == "title")
            {
                // Obj_Label_X/Y/Z are relative to the GFF parent, not the window.
                var parent = _noteControls["pintextedit"].Body;
                TextSlots.SetPosition(text, Vector3.Transform(position, SceneDb.ObjWorld[parent.Index]));
                TextSlots.SetMaxWidth(text, size.X);
                TextSlots.SetMaxHeight(text, size.Y);
            }
            else
            {
                body = PartyControl(model, _noteScene);
                MapPose(body, Vector3.Transform(position, SceneDb.ObjWorld[_noteFrame.Index]), Quaternion.Identity);
                if (tag != "pintextedit") MapClip(body, "up");
                if (DbAnim.PartByName(body, "text0") < 0 || DbAnim.PartByName(body, "text1") < 0 ||
                    TextSlots.AttachCornersToObjects(text, body, "text0", "text1") == 0 ||
                    !(TextObjects.Of(text) is { MaxWidth: > 0, MaxHeight: > 0 }))
                    throw new InvalidDataException($"Missing control text corners on {model}.");
            }
            TextSlots.SetText(text, PanelTextBytes(label));
            TextSlots.RefreshDisplay(text);
            DbAnim.ComposeFor(text);
            _noteControls.Add(tag, (body, text));
        }
        catch
        {
            TextObjects.Destroy(text);
            if (!body.IsNull) DestroyModelObject(body);
            throw;
        }
    }

    private static void ShowNoteObject(DbId id, bool visible)
    {
        if (SceneDb.ObjVisible[id.Index] == visible) return;
        SceneDb.ObjVisible[id.Index] = visible;
        SceneDb.Touch(id, Dirty.Visible);
    }

    internal void SetNoteClip(string tag, string clip)
    {
        if (!tag.EndsWith("button", StringComparison.Ordinal) || !_noteControls.TryGetValue(tag, out var control))
            throw new InvalidDataException($"Missing map note button {tag}.");
        if (clip.Length > 0) MapClip(control.Body, clip);
        ShowNoteObject(control.Body, clip.Length > 0);
        ShowNoteObject(control.Text, clip.Length > 0);
    }

    internal void PlaceNote(int x, int y, bool editable, bool focus, string notice)
    {
        if (_noteControls.Count != 5) throw new InvalidOperationException("Incomplete map note editor.");
        var rect = NoteBounds("panel");
        int width = (int)MathF.Round(rect.Z), height = (int)MathF.Round(rect.W);
        var origin = SceneDb.HitObjBMin[_noteFrame.Index];
        if (notice != _noteNotice)
        {
            if (notice.Length == 0)
            {
                TextObjects.Destroy(_noteWarning);
                _noteWarning = default;
            }
            else
            {
                if (_noteWarning.IsNull)
                    _noteWarning = NoteLabel("fnt_galahad14", Vector2.Zero, new(1, .6f, .5f, 1), true);
                TextSlots.SetMaxWidth(_noteWarning, rect.Z * TextObjects.UnitPerPixel);
                TextSlots.SetMaxHeight(_noteWarning, 40 * TextObjects.UnitPerPixel);
                TextSlots.SetPosition(_noteWarning, new(origin.X + .04f, origin.Y - .04f, .1f));
                TextSlots.SetText(_noteWarning, PanelTextBytes(notice));
            }
            _noteNotice = notice;
        }
        int extra = _noteWarning.IsNull ? 0 : 44;
        DbCamera.SetViewPort(_noteCamera, x, checked(y - extra), width, height + extra);
        DbCamera.SetPosition(_noteCamera, new(origin.X, origin.Y - extra * TextObjects.UnitPerPixel, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[_noteCamera.Index]);
        if (!_notePlaced || _noteFocus != focus || _noteEditable != editable)
        {
            TextSlots.SetCaretVisible(NoteEdit, focus && editable);
            if (!focus || !editable) { _noteDrag = false; SetNoteAnchor(-1); }
        }
        _noteFocus = focus;
        _noteEditable = editable;
        _notePlaced = true;
    }

    internal void RequestNoteView()
    {
        if (!_notePlaced) return;
        RequireNote(_noteSerial);
        RequestGuiView(_noteScene, _noteCamera);
    }

    internal void ReleaseMapNote()
    {
        _notePlaced = _noteFocus = _noteEditable = _noteDrag = false;
        _noteNotice = "";
        if (!_noteWarning.IsNull) TextObjects.Destroy(_noteWarning);
        foreach (var id in new[] { _noteDown, _noteUp, _noteBar })
            if (SceneDb.Objects.Valid(id)) DestroyModelObject(id);
        foreach (var control in _noteControls.Values)
        {
            TextObjects.Destroy(control.Text);
            if (SceneDb.Objects.Valid(control.Body)) DestroyModelObject(control.Body);
        }
        _noteControls.Clear();
        if (SceneDb.Objects.Valid(_noteFrame)) DestroyModelObject(_noteFrame);
        if (SceneDb.Cameras.Valid(_noteCamera)) DestroySceneCamera(_noteCamera);
        if (SceneDb.Scenes.Valid(_noteScene)) DestroyScene(_noteScene);
        _noteWarning = _noteFrame = _noteScene = _noteCamera = _noteDown = _noteUp = _noteBar = default;
    }

    internal Vector4 NoteBounds(string tag)
    {
        HitFeed.Sync();
        Vector3 min = SceneDb.HitObjBMin[_noteFrame.Index], max = SceneDb.HitObjBMax[_noteFrame.Index];
        (Vector3 lo, Vector3 hi) = tag switch
        {
            "panel" => (min, max),
            "scrollhooks" => (PanelHook(_noteControls["pintextedit"].Body, "scrollmax"),
                              PanelHook(_noteControls["pintextedit"].Body, "scrollmin")),
            "track" when !_noteBar.IsNull => (PanelHook(_noteBar, "max"), PanelHook(_noteBar, "min")),
            "thumb" when !_noteBar.IsNull => ThumbBounds(_noteBar),
            "scrollbar_simple" when !_noteUp.IsNull && !_noteDown.IsNull =>
                (Vector3.Min(SceneDb.HitObjBMin[_noteUp.Index], SceneDb.HitObjBMin[_noteDown.Index]),
                 Vector3.Max(SceneDb.HitObjBMax[_noteUp.Index], SceneDb.HitObjBMax[_noteDown.Index])),
            "pb_scrl_up" when !_noteUp.IsNull => Bounds(_noteUp),
            "pb_scrl_down" when !_noteDown.IsNull => Bounds(_noteDown),
            _ when _noteControls.TryGetValue(tag, out var c) => Bounds(tag is "pintextedit" or "title" ? c.Text : c.Body),
            _ => throw new InvalidDataException($"Missing CX map note control {tag}.")
        };
        var rect = new Vector4(lo.X - min.X, max.Y - hi.Y, hi.X - lo.X, hi.Y - lo.Y) / TextObjects.UnitPerPixel;
        if (!float.IsFinite(rect.LengthSquared()) || rect.W <= 0 || rect.Z <= 0 && tag is not ("track" or "scrollhooks"))
            throw new InvalidDataException($"Empty CX map note bounds {tag}: {rect}.");
        return rect;

        static (Vector3, Vector3) Bounds(DbId id) => (SceneDb.HitObjBMin[id.Index], SceneDb.HitObjBMax[id.Index]);
    }

    internal float BeginNoteScroll(float time)
    {
        if (!float.IsFinite(time) || time < 0) throw new InvalidDataException("Invalid map note rail size.");
        if (_noteBar.IsNull) _noteBar = PartyControl("scrollbar_simple", _noteScene, _noteControls["pintextedit"].Body, "scrollmin");
        SetScrollClip(_noteBar, "size", time);
        if (_noteUp.IsNull) _noteUp = PartyControl("pb_scrl_up", _noteScene, _noteBar, "up");
        if (_noteDown.IsNull) _noteDown = PartyControl("pb_scrl_down", _noteScene, _noteBar, "down");
        DbAnim.ComposeFor(_noteUp);
        DbAnim.ComposeFor(_noteDown);
        return NoteBounds("track").W;
    }

    internal void SetNoteScroll(float time, float offset, string up, string down)
    {
        if (_noteUp.IsNull || _noteDown.IsNull || !float.IsFinite(offset) || offset < 0 || offset > NoteBounds("track").W ||
            up is not ("up" or "down") || down is not ("up" or "down"))
            throw new InvalidDataException("Invalid map note scrollbar input.");
        SetScrollClip(_noteBar, "thumbsize", time);
        SetScrollClip(_noteUp, up);
        SetScrollClip(_noteDown, down);
        SetScrollOffset(_noteBar, offset);
    }

    internal string PickNote(int x, int y)
    {
        if (!_notePlaced) return "";
        DbId obj = CastPanel(_noteScene, _noteCamera, x, y, out int part);
        if (obj.IsNull) return "";
        if (obj == _noteFrame) return "panel";
        if (obj == _noteUp) return "pb_scrl_up";
        if (obj == _noteDown) return "pb_scrl_down";
        if (obj == _noteBar)
        {
            if ((uint)part >= SceneDb.MaxParts || SceneDb.PartObj[part] != obj)
                throw new InvalidOperationException("Missing CX map note rail hit.");
            return SceneDb.PartParent[part] == ScrollPart(_noteBar, "thumb") ? "scrollbar_simple:thumb" : "scrollbar_simple";
        }
        foreach (var (tag, c) in _noteControls)
            if (c.Text == obj || c.Body == obj) return tag;
        return "";
    }

    internal Vector4 NoteMetrics()
    {
        var doc = NoteDoc;
        float top = doc.SubLineScroll;
        for (int i = 0; i < doc.TopLine && i < doc.LineCount; i++) top += doc.Lines[i].Height;
        const float unit = TextObjects.UnitPerPixel;
        return new(doc.TotalHeight / unit, top / unit, doc.FontHeight, doc.VisibleLines);
    }

    internal string NoteContent(bool selected)
    {
        var doc = NoteDoc;
        ReadOnlySpan<byte> bytes = EditSelect.Joined(doc);
        if (!selected) return PanelTextString(bytes);
        int caret = EditSelect.CaretAt(doc), anchor = Math.Min(doc.SelAnchor, bytes.Length);
        return anchor < 0 ? "" : PanelTextString(bytes[Math.Min(caret, anchor)..Math.Max(caret, anchor)]);
    }

    private void SetNoteAnchor(int pos)
    {
        TextDoc doc = NoteDoc;
        if (doc.SelAnchor == pos) return;
        doc.SelAnchor = pos;
        TextObjects.Stale(doc);
    }

    private void MoveNoteCaret(int pos)
    {
        var doc = NoteDoc;
        var (line, column) = EditSelect.Locate(doc, pos);
        if (!TextSlots.SetCaretLinePos(NoteEdit, line) ||
            line < doc.LineCount && !TextSlots.SetCaretColumnPos(NoteEdit, column))
            throw new InvalidOperationException("CX rejected the map note caret.");
    }

    internal void NotePointer(int x, int y, string mode)
    {
        var doc = NoteDoc;
        if (mode == "up")
        {
            _noteDrag = false;
            EditSelect.ClearCollapsedAnchor(doc);
            return;
        }
        if (!_notePlaced || !_noteEditable || mode is not ("down" or "shift" or "double" or "drag"))
            throw new InvalidDataException("Invalid map note pointer action.");
        if (mode == "drag" && !_noteDrag) return;
        // The hook-only ctl_lvlup_sum is intentionally not a hit body. Its
        // StringGob owns both the full editable quad and the caret hit.
        var hit = CastPanel(_noteScene, _noteCamera, x, y, out _, out var point);
        if (hit.IsNull || (mode != "drag" && hit != NoteEdit)) return;
        int original = EditSelect.CaretAt(doc);
        TextSlots.MoveCaretTo(NoteEdit, point);
        if (mode == "drag") return;
        _noteDrag = mode == "down";
        int caret = EditSelect.CaretAt(doc);
        if (mode == "double")
        {
            var (from, to) = EditSelect.WordAt(EditSelect.Joined(doc), caret);
            MoveNoteCaret(to);
            SetNoteAnchor(from);
        }
        else SetNoteAnchor(mode == "shift" ? doc.SelAnchor < 0 ? original : doc.SelAnchor : caret);
    }

    // NWNAnalog is the keyboard owner. The original CGuiMan key hooks require
    // the original executable. Hand individual edit operations to StringGob,
    // and query its document for every word, cursor and selection boundary.
    internal void EditNote(string action, string text, int value, bool extend)
    {
        var doc = NoteDoc;
        if (action == "scroll" && value >= 0)
        {
            TextSlots.ScrollToPixel(NoteEdit, value);
            TextObjects.ShowAsManyLines(doc);
            return;
        }
        if (!_noteEditable || !_noteFocus || !_notePlaced)
            throw new InvalidOperationException("The active map note is not accepting keyboard input.");
        int caret = EditSelect.CaretAt(doc), length = EditSelect.Total(doc);
        int anchor = Math.Min(doc.SelAnchor, length);
        bool selected = anchor >= 0 && caret != anchor;
        int start = selected ? Math.Min(anchor, caret) : caret;
        int end = selected ? Math.Max(anchor, caret) : caret;
        int line = TextSlots.GetCaretLinePos(NoteEdit);
        _noteDrag = false;
        switch (action)
        {
            case "select_all":
                MoveNoteCaret(length);
                SetNoteAnchor(0);
                return;
            case "left": case "right": case "word_left": case "word_right":
            case "up": case "down": case "home": case "end": case "doc_home": case "doc_end":
                SetNoteAnchor(extend ? anchor < 0 ? caret : anchor : -1);
                switch (action)
                {
                    case "left": MoveNoteCaret(!extend && selected ? start : Math.Max(0, caret - 1)); break;
                    case "right": MoveNoteCaret(!extend && selected ? end : Math.Min(length, caret + 1)); break;
                    case "word_left": MoveNoteCaret(EditSelect.WordLeft(EditSelect.Joined(doc), caret)); break;
                    case "word_right": MoveNoteCaret(EditSelect.WordRight(EditSelect.Joined(doc), caret)); break;
                    case "up": TextSlots.SetCaretLinePos(NoteEdit, line - 1); break;
                    case "down": TextSlots.SetCaretLinePos(NoteEdit, line + 1); break;
                    case "home": TextSlots.SetCaretColumnPos(NoteEdit, 0); break;
                    case "end":
                        if (line < doc.LineCount) TextSlots.SetCaretColumnPos(NoteEdit, doc.Lines[line].VisibleLength);
                        break;
                    case "doc_home": MoveNoteCaret(0); break;
                    case "doc_end": MoveNoteCaret(length); break;
                }
                EditSelect.ClearCollapsedAnchor(doc);
                return;
            case "backspace": if (!selected) start = Math.Max(0, caret - 1); break;
            case "delete": if (!selected) end = Math.Min(length, caret + 1); break;
            case "word_backspace": if (!selected) start = EditSelect.WordLeft(EditSelect.Joined(doc), caret); break;
            case "word_delete": if (!selected) end = EditSelect.WordRight(EditSelect.Joined(doc), caret); break;
            case "cut": if (!selected) return; break;
            case "insert": if (text.Length == 0) return; break;
            default: throw new InvalidDataException($"Unknown map note input {action}.");
        }
        byte[] input = action == "insert" ? PanelTextBytes(text) : [];
        SetNoteAnchor(-1);
        // Slot 42 deletes forward only to this line's end. Locate each next
        // portion on the current CX document since deletion can unwrap lines.
        for (int remaining = end - start; remaining > 0; )
        {
            MoveNoteCaret(start);
            int at = TextSlots.GetCaretLinePos(NoteEdit);
            int count = Math.Min(remaining, TextSlots.GetTextLine(NoteEdit, at).Length - TextSlots.GetCaretColumnPos(NoteEdit));
            if (count <= 0 || !TextSlots.DeleteTextAtCaret(NoteEdit, count))
                throw new InvalidOperationException("CX refused to delete from the map note.");
            remaining -= count;
        }
        if (input.Length > 0 && !TextSlots.InsertTextAtCaret(NoteEdit, input))
            throw new InvalidOperationException("CX refused to insert into the map note.");
        // Slot 42 can retire the last line. An empty editor still needs a
        // writable first line for the native caret and scrollbar range.
        if (doc.LineCount == 0) TextSlots.SetText(NoteEdit, ReadOnlySpan<byte>.Empty);
        TextSlots.RefreshDisplay(NoteEdit);
        MoveNoteCaret(start + input.Length);
        TextObjects.ShowAsManyLines(doc);
    }

    private void CheckMapNote(VkBackend vk, ExtenderLog log)
    {
        // Installed map_pin_text.gui, its nested title and dialog.tlk
        // 6394/66/67/69. These are the original GUI units and bitmap font.
        const string font = "fnt_galahad14";
        int view = _mapView + 1;
        try
        {
            OpenMap(view, "pnl_mapgen_4x2", 2, 1, 16);
            Draw();
            long baseline = Draw();
            OpenNote(1, "pnl_lvlup_sum");
            AddNoteControl("pintextedit", "ctl_lvlup_sum", new(-2.03f, -1.60f, .2f), default,
                           font, "Map note", Vector2.Zero, Vector4.One);
            AddNoteControl("title", "", new(-.07f, 3.79f, .4f), new(4.2f, .25f),
                           font, "Edit pin text", new(.5f), Vector4.One);
            Button("okbutton", -2.08f, .6f, "OK");
            Button("cancelbutton", -.58f, .8f, "Cancel");
            Button("deletebutton", .91f, 1, "Delete");
            var size = NoteBounds("panel");
            var hooks = NoteBounds("scrollhooks");
            if (MathF.Abs(size.Z - 429) > .01f || MathF.Abs(size.W - 447) > .01f ||
                MathF.Abs(hooks.W - 312) > .01f || MathF.Abs(NoteBounds("pintextedit").Z - 372) > .01f)
                throw new InvalidDataException($"Wrong native map note geometry: {size} / {hooks}.");
            float span = BeginNoteScroll((312 - 3) / 30f);
            SetNoteScroll((MathF.Round(span) - 3) / 30, 0, "down", "down");
            PlaceNote(30, 50, true, true, "");
            var scene = _noteScene;
            var camera = _noteCamera;
            var edit = NoteEdit;
            var bar = _noteBar;
            var frame = SceneDb.ObjModel[_noteFrame.Index]!;
            var children = _noteControls.Values.SelectMany(p => new[] { p.Text, p.Body })
                .Where(id => !id.IsNull).ToArray();
            // The catalog can resolve a GUI font name to a TTF or a bitmap.
            // Observe the atlas CX chose after the regular frame pump.
            Draw();
            long deadline = Environment.TickCount64 + 10_000;
            while (TextAtlas.Due && Environment.TickCount64 < deadline) Draw();
            long shown = Draw();
            log.Info($"Note submitted draws={shown}/{baseline}, vertices={string.Join(",", _noteControls.Values.Select(c => TextObjects.Of(c.Text)!.QuadVerts))}, caret={NoteDoc.CaretRun}, font={NoteDoc.Font?.Name}, atlas={NoteDoc.Font?.Atlas}, pending={TextAtlas.Due}.");
            if (shown <= baseline || DbGui.LastIssued < 6 || _noteControls.Values.Any(c => TextObjects.Of(c.Text)!.QuadVerts == 0) ||
                NoteDoc.CaretRun < 0 || NoteDoc.Font == null || (NoteDoc.Font.Ttf ? TextAtlas.VkImage((int)NoteDoc.Font.Atlas) : VkTextures.Image((int)NoteDoc.Font.Atlas)).IsNull)
                throw new InvalidDataException($"Missing native map note labels, caret or atlas: {NoteStats}.");
            foreach (string tag in new[] { "title", "okbutton", "cancelbutton", "deletebutton", "pintextedit", "pb_scrl_up", "pb_scrl_down" })
            {
                var (x, y) = Center(tag);
                string hit = PickNote(x, y);
                if (hit != tag) throw new InvalidDataException($"Native map note expected {tag} at {x},{y}, got {hit}.");
            }
            var (px, py) = Center("pintextedit");
            NotePointer(px, py, "double");
            Draw();
            if (NoteContent(true) != "note" || NoteDoc.SelRun < 0)
                throw new InvalidDataException("Missing native map note word selection.");
            EditNote("insert", "pin\nSecond", 0, false);
            if (NoteContent(false) != "Map pin\nSecond" || NoteMetrics().X <= 0 || NoteDoc.LineCount != 2)
                throw new InvalidDataException("CX lost an authored map note edit.");
            EditNote("word_left", "", 0, true);
            if (NoteContent(true) != "Second") throw new InvalidDataException("Wrong current map note selection.");
            EditNote("cut", "", 0, false);
            EditNote("backspace", "", 0, false);
            if (NoteContent(false) != "Map pin") throw new InvalidDataException("Native map note deletion failed.");
            SetNoteClip("deletebutton", "");
            SetNoteClip("okbutton", "disabled");
            PlaceNote(30, 50, false, false, "");
            Draw();
            var (dx, dy) = Center("deletebutton");
            if (PickNote(dx, dy) == "deletebutton" || NoteDoc.CaretVisible)
                throw new InvalidDataException("Hidden map note controls still active.");
            bool refused = false;
            try { EditNote("insert", "!", 0, false); }
            catch (InvalidOperationException) { refused = true; }
            if (!refused || NoteContent(false) != "Map pin") throw new InvalidDataException("Modified a pending note.");
            ReleaseMapNote();
            long restored = Draw();
            log.Info($"Note released scene={SceneDb.Scenes.Valid(scene)}, camera={SceneDb.Cameras.Valid(camera)}, refs={ModelCache.RefsOf(frame)}, bar={SceneDb.Objects.Valid(bar)}, edit={SceneDb.Objects.Valid(edit)}, children={children.Count(id => SceneDb.Objects.Valid(id))}, baseline={baseline}, restored={restored}.");
            if (NoteStats != null || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
                SceneDb.Objects.Valid(bar) || SceneDb.Objects.Valid(edit) || children.Any(id => SceneDb.Objects.Valid(id)) ||
                ModelCache.RefsOf(frame) != 0 || restored != baseline)
                throw new InvalidDataException("Map note retirement did not restore the active map.");
            refused = false;
            try { RequireNote(1); }
            catch (InvalidOperationException) { refused = true; }
            if (!refused) throw new InvalidOperationException("Retired note still accepted input.");
            log.Info($"CX map note editor verified. Scene={scene.Value} draws={shown} rail={span}.");

            (int X, int Y) Center(string tag)
            {
                var r = NoteBounds(tag);
                return (30 + (int)(r.X + r.Z * .5f), 50 + (int)(size.W - r.Y - r.W * .5f));
            }
        }
        finally { ReleaseMapPanel(); }

        void Button(string tag, float x, float z, string label)
            => AddNoteControl(tag, "ctl_btn_pre_116", new(x, -2.15f, z), default, font, label, new(.5f), Vector4.One);

        long Draw()
        {
            var before = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var after = GuiTotals();
            if (after.Submits != before.Submits + 1 || after.Draws <= before.Draws || !GuiPass.Capturing ||
                vk.HostFrameHeld || vk.Presents != 0 || vk.Faults != 0 || AlloyGate.Failed)
                throw new InvalidOperationException($"Map note submission failed. {GuiPassVk.Stats()}");
            return after.Draws - before.Draws;
        }
    }
}
