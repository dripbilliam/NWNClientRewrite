using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// This nonmodal local window shares the caller's input cycle and CX flush.
internal sealed unsafe partial class DebugSelector : IServerNuiDebug
{
    private const string DebugWindow = "DebugSelector";
    internal Nuklear.Bounds Rect { get; private set; }
    internal readonly Dictionary<string, Nuklear.Bounds> Widgets = new();
    private bool _showCache, _showStreams = true, _moved;
    private readonly HashSet<int> _expandedMounts = new();
    private Mount[]? _mounts;
    private long _audioSource;
    private readonly Dictionary<int, long> _expandedAudio = new();
    private (long Source, int Slot, long Playback, float Length, float Value)? _seek;

    internal void CancelDrag() => _seek = null;

    private bool DebugButton(nint ctx, string key, string label)
    {
        Widgets[key] = nk_widget_bounds(ctx);
        return nk_button_label(ctx, label) != 0 && CanActivate;
    }

    private bool DebugToggle(nint ctx, string key, string label, bool value)
    {
        Widgets[key] = nk_widget_bounds(ctx);
        int active = value ? 1 : 0;
        return nk_checkbox_label(ctx, label, &active) != 0 && CanActivate ? active != 0 : value;
    }

    private bool ChildHeader(nint ctx, string name)
    {
        nk_layout_row_template_begin(ctx, 24);
        nk_layout_row_template_push_dynamic(ctx);
        nk_layout_row_template_push_static(ctx, 65);
        nk_layout_row_template_end(ctx);
        nk_label(ctx, name, TextLeft);
        return !DebugButton(ctx, "close:" + name, "Close");
    }

    private void DrawResources(nint ctx, float height)
    {
        if (_mounts == null || !Data.Sources.SequenceEqual(_mounts)) _expandedMounts.Clear();
        _mounts = Data.Sources;
        nk_layout_row_dynamic(ctx, height, 1);
        if (nk_group_begin(ctx, "MountedResources", Border) == 0) return;
        try
        {
            nk_layout_row_dynamic(ctx, 24, 1);
            if (DebugButton(ctx, "cache", (_showCache ? "− " : "+ ") + "ResMan Cache"))
                _showCache = !_showCache;
            if (_showCache)
            {
                nk_label(ctx, "Source-byte cache usage and demand counters", TextLeft);
                nk_layout_row_dynamic(ctx, 21, 2);
                foreach (var metric in Data.Metrics)
                {
                    nk_label(ctx, metric.Label, TextLeft);
                    nk_label(ctx, metric.Value, TextLeft);
                }
                nk_layout_row_dynamic(ctx, 24, 1);
            }
            for (int i = 0; i < Data.Sources.Length; ++i)
            {
                var source = Data.Sources[i];
                bool open = _expandedMounts.Contains(i);
                if (DebugButton(ctx, "source:" + i, $"{(open ? "−" : "+")} {source.Priority,6} {source.Name}"))
                {
                    if (open) _expandedMounts.Remove(i);
                    else _expandedMounts.Add(i);
                    open = !open;
                }
                if (open) nk_label(ctx, $"Entries    {source.Entries}", TextLeft);
            }
        }
        finally { nk_group_end(ctx); }
    }

    private void DrawAudio(nint ctx)
    {
        if (_audioSource != Data.Source)
        {
            _audioSource = Data.Source;
            _expandedAudio.Clear();
            CancelDrag();
        }
        foreach (var pair in _expandedAudio)
            if (!Data.Streams.Any(r => r.Slot == pair.Key && r.Playback == pair.Value))
                _expandedAudio.Remove(pair.Key);

        nk_layout_row_dynamic(ctx, 24, 1);
        if (DebugButton(ctx, "streams", _showStreams ? "− Streams" : "+ Streams"))
            _showStreams = !_showStreams;
        if (!_showStreams) { CancelDrag(); return; }
        foreach (var row in Data.Streams)
        {
            int slot = row.Slot;
            bool open = _expandedAudio.TryGetValue(slot, out var token) && token == row.Playback;
            string label = $"{slot}: {row.Name} v:{row.Gain / Data.MaxGain:P0} {row.Position:F1}s/{row.Length:F1}s";
            nk_layout_row_dynamic(ctx, 24, 1);
            if (DebugButton(ctx, "stream:" + slot, (open ? "− " : "+ ") + label))
            {
                if (open) _expandedAudio.Remove(slot);
                else _expandedAudio[slot] = row.Playback;
                open = !open;
            }
            if (!open) continue;
            nk_layout_row_dynamic(ctx, 24, 3);
            if (DebugButton(ctx, "pause:" + slot, "Play/Pause")) Stream(row, "pause_toggle");
            bool loop = DebugToggle(ctx, "loop:" + slot, "Looping", row.Loop);
            if (loop != row.Loop) Stream(row, "loop", loop);
            if (DebugButton(ctx, "reset:" + slot, "Reset")) Stream(row, "reset");
            nk_layout_row_template_begin(ctx, 24);
            nk_layout_row_template_push_static(ctx, 78);
            nk_layout_row_template_push_dynamic(ctx);
            nk_layout_row_template_end(ctx);
            nk_label(ctx, "Volume", TextLeft);
            Widgets["gain:" + slot] = nk_widget_bounds(ctx);
            float gain = Math.Clamp(row.Gain, 0, Data.MaxGain);
            if (row.Fading) nk_widget_disable_begin(ctx);
            try
            {
                if (nk_slider_float(ctx, 0, &gain, Data.MaxGain, 1) != 0 && CanActivate && !row.Fading && LeftHeld)
                    Stream(row, "gain", gain);
            }
            finally { if (row.Fading) nk_widget_disable_end(ctx); }

            nk_label(ctx, "Position", TextLeft);
            var track = Widgets["seek:" + slot] = nk_widget_bounds(ctx);
            if (row.Length <= 0) { nk_spacer(ctx); continue; }
            // Keep a pending seek separate from the moving playhead. Only
            // a release on the same playback may send a position in seconds.
            float position = Math.Clamp(row.Position, 0, row.Length);
            if (_seek is { } pending && pending.Source == Data.Source && pending.Slot == slot &&
                pending.Playback == row.Playback && pending.Length == row.Length)
            {
                position = pending.Value;
                if (!LeftHeld)
                {
                    CancelDrag();
                    if (CanActivate) Stream(row, "seek", position);
                }
            }
            float step = row.Length / Math.Max(1, track.W);
            if (nk_slider_float(ctx, 0, &position, row.Length, step) != 0 && CanActivate && LeftHeld)
                _seek = (Data.Source, slot, row.Playback, row.Length, position);
        }
    }

    public void Draw(nint ctx, int width, int height)
    {
        Widgets.Clear();
        if (ctx == 0 || width <= 0 || height <= 0) throw new InvalidOperationException("Invalid debug window frame.");
        if (!CanActivate) CancelDrag();
        float resources = Math.Clamp(60 + 28 * Data.Sources.Length, _showCache ? 200 : 70, 240);
        float w = Math.Min(width, ResMan || Sound || Dm ? 480 : 315);
        float h = Math.Min(height, 85 + (ResMan ? resources + 32 : 0) + (Dm ? 100 : 0) +
            (Sound ? 60 + (_showStreams ? Data.Streams.Length * 28 + _expandedAudio.Count * 84 : 0) : 0));
        var desired = new Nuklear.Bounds {
            X = Math.Clamp(X, 0, width - w), Y = Math.Clamp(Y, 0, height - h), W = w, H = h
        };
        if (!desired.Equals(Rect) && nk_window_find(ctx, DebugWindow) != 0)
            nk_window_set_bounds(ctx, DebugWindow, desired);
        uint flags = Border | Movable | Title | Closable;
        if (!CanActivate) flags |= NoInput;
        bool visible = nk_begin_titled(ctx, DebugWindow, "Debug", desired, flags) != 0;
        var was = (ResMan, Dm, Sound);
        try
        {
            Rect = nk_window_get_bounds(ctx);
            if (visible)
            {
                nk_layout_row_dynamic(ctx, 25, 3);
                ResMan = DebugToggle(ctx, "ResMan", "ResMan", ResMan);
                Dm = DebugToggle(ctx, "DM", "DM", Dm);
                Sound = DebugToggle(ctx, "Sound", "Sound", Sound);
                if (ResMan && (ResMan = ChildHeader(ctx, "ResMan"))) DrawResources(ctx, resources);
                if (Dm && (Dm = ChildHeader(ctx, "DM"))) DrawDm(ctx);
                if (Sound && (Sound = ChildHeader(ctx, "Sound"))) DrawAudio(ctx);
            }
        }
        finally { nk_end(ctx); }
        if (!Sound || !LeftHeld || !visible) CancelDrag();
        if (!Sound) { _expandedAudio.Clear(); _showStreams = true; }
        if (!ResMan) { _expandedMounts.Clear(); _mounts = null; _showCache = false; }
        if (!visible)
        {
            // This window is never minimizable. The native close button sets
            // HIDDEN only. Request retirement after nk_end so nk_clear frees it.
            if (nk_window_find(ctx, DebugWindow) == 0)
                throw new InvalidOperationException("Nuklear rejected the debug selector.");
            nk_window_close(ctx, DebugWindow);
            Rect = default;
            Widgets.Clear();
            if (CanActivate) TitleClosed();
            return;
        }
        int x = Math.Clamp((int)Rect.X, 0, width - (int)w);
        int y = Math.Clamp((int)Rect.Y, 0, height - (int)h);
        if (X != x || Y != y) { X = x; Y = y; _moved = true; }
        if (CanActivate && (was != (ResMan, Dm, Sound) || _moved && !LeftHeld))
        {
            _moved = false;
            LayoutChanged();
        }
    }
}
