using System.Numerics;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // CX EditSelect accepts exactly one live keyboard owner. The panels
    // supply their actual control focus and retain their own text objects.
    private sealed class PanelEditor
    {
        private static PanelEditor? _focused;
        private DbId _edit;
        private string? _copy;
        private TextDoc Document => TextObjects.Of(_edit) ??
            throw new InvalidOperationException("Missing CX editor document.");

        internal PanelEditor(DbId edit)
        {
            _edit = edit;
            if (Document.CaretVisible) TextSlots.SetCaretVisible(_edit, false);
        }

        internal bool Focused => _focused == this;

        internal void Focus(bool active)
        {
            if (!active)
            {
                if (!Focused) return;
                EditSelect.BlurStandalone(_edit);
                _focused = null;
                TextSlots.SetCaretVisible(_edit, false);
                _copy = null;
                return;
            }
            _ = Document;
            if (Focused) return;
            _focused?.Focus(false);
            EditSelect.FocusStandalone(_edit, Backspace, value => _copy = value, WindowInputs.EditKeys);
            _focused = this;
            TextSlots.SetCaretVisible(_edit, true);
        }

        internal void Close()
        {
            Focus(false);
            _edit = default;
        }

        internal Vector4 Metrics()
        {
            var doc = Document;
            float top = doc.SubLineScroll;
            for (int i = 0; i < doc.TopLine && i < doc.LineCount; i++) top += doc.Lines[i].Height;
            const float unit = TextObjects.UnitPerPixel;
            return new(doc.TotalHeight / unit, top / unit, doc.FontHeight, doc.VisibleLines);
        }

        internal static (int From, int To) Selection(TextDoc doc)
        {
            int total = EditSelect.Total(doc), caret = EditSelect.CaretAt(doc);
#if NWNANALOG_STANDALONE
            return CX.Framework.RustHost.EditRange(doc.SelAnchor, caret, total);
#else
            // The retained v0.16.5 build predates the Rust document export.
            int anchor = Math.Min(doc.SelAnchor, total);
            return anchor < 0 ? (0, 0) : (Math.Min(caret, anchor), Math.Max(caret, anchor));
#endif
        }

        internal string Content(bool selected)
        {
            var doc = Document;
            ReadOnlySpan<byte> bytes = EditSelect.Joined(doc);
            if (!selected) return PanelTextString(bytes);
            var (from, to) = Selection(doc);
            return PanelTextString(bytes[from..to]);
        }

        private void MoveCaret(int pos)
        {
            var doc = Document;
            var (line, column) = EditSelect.Locate(doc, pos);
            if (!TextSlots.SetCaretLinePos(_edit, line) ||
                line < doc.LineCount && !TextSlots.SetCaretColumnPos(_edit, column))
                throw new InvalidOperationException("CX rejected the editor caret.");
        }

        internal void Pointer(DbId scene, DbId camera, int x, int y, string mode)
        {
            // A captured release may arrive after another control took focus.
            if (mode == "up" && !Focused) return;
            if (!Focused || !SceneDb.Objects.Valid(_edit) || SceneDb.ObjScene[_edit.Index] != scene ||
                !SceneDb.Scenes.Valid(scene) || !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene ||
                mode is not ("down" or "shift" or "double" or "drag" or "up"))
                throw new InvalidOperationException("Invalid CX editor pointer input.");
            if (mode == "up") { EditSelect.MouseUp(); return; }
            var hit = CastPanel(scene, camera, x, y, out _, out var point);
            if (hit.IsNull || (mode != "drag" && hit != _edit)) return;
            EditSelect.PointerStandalone(_edit, point, mode == "drag", mode == "double", mode == "shift");
        }

        // One engine backspace, also used by CX for each byte of a selection.
        private void Backspace()
        {
            int caret = EditSelect.CaretAt(Document);
            if (caret > 0) DeleteByte(caret - 1);
        }

        private void DeleteByte(int at)
        {
            MoveCaret(at);
            if (!TextSlots.DeleteTextAtCaret(_edit, 1)) throw new InvalidOperationException("CX refused an editor deletion.");
            if (Document.LineCount == 0) TextSlots.SetText(_edit, ReadOnlySpan<byte>.Empty);
            MoveCaret(at);
        }

        // CX consumes shortcuts, word and range edits. A declined key is an
        // ordinary edit-box input, e.g. one cursor step or a single backspace.
        internal string? Input(string action, string text, int value, int mods)
        {
            var doc = Document;
            if (action == "scroll" && value >= 0)
            {
                TextSlots.ScrollToPixel(_edit, value);
                TextObjects.ShowAsManyLines(doc);
                return null;
            }
            if (!Focused)
                throw new InvalidOperationException("The CX editor does not own keyboard focus.");
            _copy = null;
            if (action == "insert")
            {
                byte[] input = PanelTextBytes(text);
                if (input.Length == 0) return null;
                try
                {
                    EditSelect.BeforeText();
                    int pos = EditSelect.CaretAt(doc);
                    int length = checked(EditSelect.Total(doc) + input.Length);
                    if (!TextSlots.InsertTextAtCaret(_edit, input) || EditSelect.Total(doc) != length ||
                        !EditSelect.Joined(doc).Slice(pos, input.Length).SequenceEqual(input))
                        throw new InvalidOperationException("CX did not retain the complete insertion.");
                    MoveCaret(pos + input.Length);
                }
                finally { Array.Clear(input); }
            }
            else if (action != "key") throw new InvalidDataException($"Unknown editor input {action}.");
            else if (!EditSelect.OnKey(checked((uint)value), mods))
            {
                int caret = EditSelect.CaretAt(doc), length = EditSelect.Total(doc);
                int line = TextSlots.GetCaretLinePos(_edit);
                var keys = WindowInputs.EditKeys;
                bool ctrl = (mods & keys.CtrlMask) != 0;
                switch (value)
                {
                    case var _ when value == keys.Backspace: Backspace(); break;
                    case var _ when value == keys.Delete: if (caret < length) DeleteByte(caret); break;
                    case var _ when value == keys.Left: MoveCaret(Math.Max(0, caret - 1)); break;
                    case var _ when value == keys.Right: MoveCaret(Math.Min(length, caret + 1)); break;
                    case var _ when value == keys.Up: TextSlots.SetCaretLinePos(_edit, line - 1); break;
                    case var _ when value == keys.Down: TextSlots.SetCaretLinePos(_edit, line + 1); break;
                    case var _ when value == keys.Home:
                        if (ctrl) MoveCaret(0);
                        else TextSlots.SetCaretColumnPos(_edit, 0);
                        break;
                    case var _ when value == keys.End:
                        if (ctrl) MoveCaret(length);
                        else if (line < doc.LineCount) TextSlots.SetCaretColumnPos(_edit, doc.Lines[line].VisibleLength);
                        break;
                    // Modern editing can be disabled in CX. A declined
                    // selection shortcut has no ordinary text to insert.
                    case var _ when ctrl && (value == keys.A || value == keys.C || value == keys.X): break;
                    default: throw new InvalidDataException($"Unhandled editor key {value}.");
                }
            }
            TextSlots.RefreshDisplay(_edit);
            TextObjects.ShowAsManyLines(doc);
            string? copy = _copy;
            _copy = null;
            return copy;
        }
    }
}
