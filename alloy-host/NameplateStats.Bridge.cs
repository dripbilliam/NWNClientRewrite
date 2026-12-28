#if NWNANALOG_STANDALONE
using CX.Ui;

namespace CX.Services.Nameplate;

public sealed unsafe partial class NameplateService
{
    private sealed class PlateRecording
    {
        internal long Draws;
        internal int Portraits;
        internal int Frame, End;
        internal UiDrawList? Band;
        internal bool Submitted => Band != null && Frame == UiHost.DrawFrameNo && Band.VertN >= End;
    }

    private static PlateRecording? _recording;

    internal static void ObserveStandalone()
    {
        if (!StandaloneActive || _plates is not { DrawContent: { } draw } window || _recording != null)
            throw new InvalidOperationException("Expected an unobserved nameplate window.");
        var sample = _recording = new PlateRecording();
        window.DrawContent = () =>
        {
            var layer = UiHostService.Windows(window.DrawBand);
            int start = layer.VertN / VertexBatch.Floats;
            // The first command can merge into the previous window's last one.
            int first = Math.Max(0, layer.CmdN - 1);
            bool recording = TextRig.RecordingInto(layer);
            sample.Band = null;
            sample.Portraits = 0;
            draw();
            // A gated draw can retain the preceding spans in scratch storage.
            if (!recording || layer.VertN / VertexBatch.Floats == start) return;
            sample.Band = layer;
            sample.Frame = UiHost.DrawFrameNo;
            sample.End = layer.VertN;
            if (_spans.N > 0 && _spans.End[_spans.N - 1] > 0) ++sample.Draws;
            for (int i = first; i < layer.CmdN; ++i)
            {
                ref readonly var cmd = ref layer.Cmds[i];
                if (cmd.Kind != UiDrawKind.Portrait) continue;
                int added = cmd.First + cmd.Count - Math.Max(start, cmd.First);
                if (added > 0) sample.Portraits += added / 6;
            }
        };
    }

    internal static object? StandaloneStats(int tracked)
    {
        if (_recording is not { } sample || StandaloneInput is not { } input) return null;
        int held = 0, vertices = 0;
        // The original statistic counts tracked entries with a portrait key.
        foreach (var e in _table.Entries)
            if (e.Used && e.PortraitResref.Length != 0) ++held;
        var rows = new List<object>();
        int cur = _hitCur;
        bool submitted = sample.Submitted;
        for (int i = 0; submitted && i < _spans.N; ++i)
        {
            var entry = _table.Visible[_spans.Entry[i]];
            if (!entry.Used || entry.Identity?.Resolve(input) is not { Visible: true, Retired: false }) continue;
            int count = (_spans.End[i] - (i == 0 ? 0 : _spans.End[i - 1])) / VertexBatch.Floats;
            vertices += count;
            Hit box = default;
            for (int h = 0; h < _hitCount[cur]; ++h)
                if (_hits[cur][h].Id == entry.Id) { box = _hits[cur][h]; break; }
            rows.Add(new
            {
                id = entry.Id, type = entry.Type, plated = entry.Plated, bubble = entry.ShowBubble,
                lines = entry.LineCount, anchorX = entry.AnchorX, anchorY = entry.AnchorY,
                damage = entry.Damage, name = entry.Name, portrait = entry.PortraitResref,
                alpha = entry.Alpha, vertices = count,
                channel = entry.TopLine < 0 ? -1 : entry.Lines[entry.TopLine].Channel,
                hit = box.W > 0, x = (int)(box.X + box.W * .5f), y = (int)(box.Y + box.H * .5f)
            });
        }
        return new
        {
            window = _plates != null, enabled = Suppressing, draws = sample.Draws, vertices,
            tracked, visible = rows.Count, overflow = _table.Overflow,
            portraits = submitted ? sample.Portraits : 0, held, clicks = _standaloneClicks, rows
        };
    }
}
#endif
