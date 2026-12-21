using System.Numerics;
using CX.Alloy.Seam;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int LoginSelector = 10, LoginChoice = 100;
        private Dropdown? _loginDrop;
        private Window? _loginDropWindow;
        private VertexBatch? _loginDropBatch;
        private Vector4 _loginSelectorBox;
        private int _loginDropVertices, _loginListVertices;

        private void SetLoginDropItem(int slot, string label)
        {
            int index = slot - LoginChoice;
            if (Role != Login || (uint)index > 64 || string.IsNullOrWhiteSpace(label) ||
                label.AsSpan().ContainsAny('\r', '\n', '\0'))
                throw new InvalidDataException("Invalid login selector entry.");
            var drop = _loginDrop ??= new Dropdown();
            if (index == 0)
            {
                // A replacement roster invalidates the old indices, even if the
                // pressed row has the same ordinal in both publications.
                drop.Close();
                drop.Selected = -1;
                drop.Choices = [];
                _loginDropVertices = _loginListVertices = 0;
            }
            if (drop.Choices.Length != index)
                throw new InvalidOperationException("Out-of-order login selector entry.");
            Array.Resize(ref drop.Choices, index + 1);
            drop.Choices[index] = label;
        }

        private void PlaceLoginDrop(int enabled, int selected)
        {
            var drop = _loginDrop ??= new Dropdown();
            bool selectable = (enabled & (1 << LoginSelector)) != 0;
            if (selected < -1 || selected >= drop.Choices.Length || selectable && drop.Choices.Length == 0)
                throw new InvalidOperationException("Invalid login selector state.");
            if (!selectable || selected != drop.Selected) drop.Close();
            drop.Selected = selected;
            if (_loginDropWindow != null) return;
            // The installed edit box is attached to the dialog. Its local
            // bounds stay fixed as the GUI camera moves or the scale changes.
            _loginSelectorBox = Bounds(LoginSelector);
            if (_loginSelectorBox.Z <= 0 || _loginSelectorBox.W <= 0)
                throw new InvalidOperationException("Missing login selector bounds.");
            _loginDropWindow = new Window(0, 0, 0, 0)
            {
                Focusable = false, HitTestOverride = static (_, _) => false, DrawOver = DrawLoginDrop
            };
        }

        private static void OpenLoginDrop(Dropdown drop, Window box) =>
            drop.OpenAt(drop.Choices, drop.Selected, null, box.X, box.Y, box.Y + box.H,
                box.W, box.H, TextRig.ViewportH);

        private void DrawLoginDrop()
        {
            _loginDropVertices = _loginListVertices = 0;
            if (!_requested || !_placed) return;
            if (_loginDropWindow is not { } box || _loginDrop is not { } drop ||
                !TextRig.Ready || TextRig.Atlas is not { } face)
                throw new InvalidOperationException("Missing login selector owner or font.");
            var panel = WindowInputs.PanelRect(_camera, SeamFrame.GuiScale);
            if (!panel.Valid) throw new InvalidOperationException("Missing login panel viewport.");
            float x = panel.X + _loginSelectorBox.X * panel.Scale;
            float y = TextRig.ViewportH - panel.Y - panel.H + _loginSelectorBox.Y * panel.Scale;
            float w = _loginSelectorBox.Z * panel.Scale, h = _loginSelectorBox.W * panel.Scale;
            bool moved = x != box.X || y != box.Y || w != box.W || h != box.H;
            box.X = x; box.Y = y; box.W = w; box.H = h;
            if (drop.Open && (moved || drop.Y + drop.H > TextRig.ViewportH)) OpenLoginDrop(drop, box);

            var batch = _loginDropBatch ??= new VertexBatch(face.SolidU, face.SolidV);
            batch.Reset(face.SolidU, face.SolidV);
            string label = drop.Selected < 0 ? "" : drop.Choices[drop.Selected];
            Dropdown.DrawBox(batch, face, x, y, x + w, y + h, y + (h - face.LineHeight) * .5f + face.Ascent,
                label, PanelChrome.C(PanelChrome.Input, 0f), PanelChrome.Tx,
                (_enabled & (1 << LoginSelector)) != 0 ? 1f : KnobPanel.OffAlpha);
            int closed = batch.VertexCount;
            drop.Draw(batch, face, face.Ascent, PanelChrome.C(PanelChrome.ListBg),
                PanelChrome.C(PanelChrome.Selected), PanelChrome.Tx);
            var layer = UiHostService.Windows(UiLayer.Popup);
            int before = layer.VertN;
            TextRig.DrawBatch(batch.AsSpan(), batch.VertexCount);
            _loginDropVertices = (layer.VertN - before) / VertexBatch.Floats;
            _loginListVertices = Math.Max(0, _loginDropVertices - closed);
        }

        // Dropdown takes physical top-left window input. The regular GUI
        // pick has a bottom-left origin and supplies the closed-box hit.
        internal int LoginDropInput(int action, int x, int y, int value)
        {
            RequireActive();
            if (Role != Login) throw new InvalidOperationException("Wrong login selector owner.");
            if (action == 5) { _loginDrop?.Close(); return -1; }
            if (!_placed || _loginDrop is not { } drop || _loginDropWindow is not { } box)
                throw new InvalidOperationException("Missing login selector.");
            if ((uint)action > 4) throw new ArgumentOutOfRangeException(nameof(action));
            if (_presents == 0 || _loginDropVertices == 0 || (_enabled & (1 << LoginSelector)) == 0)
                return -1;
            if (action == 0)
            {
                if (!drop.Open && Pick(x, TextRig.ViewportH - y) == LoginSelector) OpenLoginDrop(drop, box);
            }
            else if (drop.Open)
            {
                switch (action)
                {
                    case 1:
                        drop.MouseDown(x, y, out int picked);
                        if (picked >= 0) return picked;
                        break;
                    case 2: drop.MouseUp(); break;
                    case 3: drop.MouseMove(x, y); break;
                    case 4: drop.MouseWheel(value); break;
                }
            }
            return drop.Open ? -2 : -1;
        }

        private int PickLoginDrop(int x, int y)
        {
            if (_loginDrop is not { Open: true } drop) return -1;
            int row = drop.ItemAt(x, TextRig.ViewportH - y);
            return row < 0 ? -1 : LoginChoice + drop.ChoiceAt(row);
        }

        private Vector4 LoginDropBounds(int slot)
        {
            int index = slot - LoginChoice;
            if (_loginDrop is not { Open: true } drop || (uint)index >= (uint)drop.Shown) return default;
            var panel = WindowInputs.PanelRect(_camera, SeamFrame.GuiScale);
            if (!panel.Valid) throw new InvalidOperationException("Missing login panel viewport.");
            float row = drop.ItemTop(index);
            float top = Math.Max(row, drop.List.Y), bottom = Math.Min(row + drop.ItemH, drop.List.Y + drop.List.H);
            if (top >= bottom) return default;
            float width = drop.List.W - (drop.List.Overflows ? drop.List.Width : 0);
            return new Vector4(drop.List.X - panel.X, top - (TextRig.ViewportH - panel.Y - panel.H),
                width, bottom - top) / panel.Scale;
        }

        private object LoginDropStats => new
        {
            count = _loginDrop?.Choices.Length ?? 0, selected = _loginDrop?.Selected ?? -1,
            open = _loginDrop?.Open == true, vertices = _loginDropVertices, listVertices = _loginListVertices
        };

        private void ReleaseLoginDrop()
        {
            if (_loginDropWindow != null) UiHost.Unregister(_loginDropWindow);
            _loginDropWindow = null;
            _loginDrop?.Close();
            _loginDrop = null;
            _loginDropBatch = null;
            _loginDropVertices = _loginListVertices = 0;
        }
    }
}
