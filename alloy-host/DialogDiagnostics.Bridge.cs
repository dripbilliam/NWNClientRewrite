#if NWNANALOG_STANDALONE
using CX.Ui;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    private static DialogObservation? _observation;

    // Opt-in only. Account for this one window, even when adjacent commands
    // coalesce in the same UiHost band. Do not keep an expired frame alive.
    private sealed class DialogObservation
    {
        private WeakReference<DialogFrame>? _drawn;
        private int _stamp, _end, _vertices;
        private UiDrawList? _band;

        internal void ObserveDraw()
        {
            _band = null;
            var layer = UiHostService.Windows(_window!.DrawBand);
            int start = layer.VertN;
            bool recording = TextRig.RecordingInto(layer);
            Draw();
            if (!recording || layer.VertN <= start || _frame is not { } frame) return;
            if (_drawn == null) _drawn = new(frame);
            else _drawn.SetTarget(frame);
            _stamp = UiHost.DrawFrameNo;
            _end = layer.VertN;
            _vertices = (_end - start) / VertexBatch.Floats;
            _band = layer;
        }

        internal int Vertices(DialogFrame? frame) =>
            _band != null && _stamp == UiHost.DrawFrameNo && _band.VertN >= _end &&
            _drawn != null && _drawn.TryGetTarget(out var seen) && ReferenceEquals(seen, frame)
                ? _vertices : 0;
    }

    internal static object? StandaloneStats(long serial)
    {
        if (_observation == null || !StandaloneActive) return null;
        lock (_built.Sync)
        {
            if (_engineOwns || (!_visible && _frame == null)) return null;
            var frame = _frame;
            int vertices = _observation.Vertices(frame);
            var rows = new object[_replies.Length];
            for (int i = 0; i < rows.Length; ++i)
            {
                int x = -1, y = -1;
                if (vertices > 0 && frame != null)
                    foreach (var hit in frame.Hits)
                    {
                        if (hit.Index != i) continue;
                        x = (int)(hit.X + hit.W * .5f);
                        y = (int)(frame.PanelY + frame.TitleH + hit.Y + hit.H * .5f - _scroll);
                        break;
                    }
                rows[i] = new { id = _replies[i].ServerIndex, selectable = _replies[i].Selectable, x, y,
                    hit = _open && x >= 0 && y >= 0 && HitTestContent(frame, x, y) == i };
            }
            return new
            {
                serial, visible = _visible, open = _open, owner = _dialogId, page = _pageId,
                speakerName = _speakerName, text = _npcText, portrait = _portraitResref, vertices, rows
            };
        }
    }
}
#endif