using CX.Services.Chat;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection
{
    internal Window? VoiceWindow { get; private set; }
    private long _voiceRevision;
    private readonly bool _checkVoice = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_VOICE_MENU_CHECK") == "1";

#if NWNANALOG_STANDALONE
    internal (byte Hotkey, string Text)[]? VoicePage { get; private set; }
    internal int VoiceVertices { get; private set; }

    private void ObserveVoiceDraw(Window window)
    {
        // Adjacent text commands can merge. Count just this original draw's append.
        int start = 0;
        Action begin = () => start = UiHostService.Windows(window.DrawBand).VertN;
        window.DrawContent = begin + window.DrawContent;
        window.DrawContent += () =>
            VoiceVertices = (UiHostService.Windows(window.DrawBand).VertN - start) / VertexBatch.Floats;
    }
#endif

    internal void InstallVoice()
    {
        if (VoiceWindow != null) throw new InvalidOperationException("Quick Chat is already registered.");
#if NWNANALOG_STANDALONE
        if (!ChatService.StandaloneAreaActive || VoiceMenu.Panel.Select != null)
            throw new InvalidOperationException("No free Quick Chat surface.");
#endif
        VoiceWindow = VoiceMenu.NewWindow();
#if NWNANALOG_STANDALONE
        if (_checkVoice) ObserveVoiceDraw(VoiceWindow);
#endif
        VoiceMenu.Panel.Select = index => Events.Enqueue(("voice", index, _voiceRevision, "", ""));
    }

    // Category changes invalidate uncollected clicks, but not the other chat events.
    private void DropVoiceEvents()
    {
        for (int n = Events.Count; n > 0; --n)
        {
            var action = Events.Dequeue();
            if (action.Kind != "voice") Events.Enqueue(action);
        }
    }

    internal void SetVoicePage(long revision, (byte Hotkey, string Text)[]? rows)
    {
        if (VoiceWindow == null || revision <= _voiceRevision)
            throw new InvalidOperationException("Stale Quick Chat category.");
#if NWNANALOG_STANDALONE
        VoicePage = rows;
        VoiceVertices = 0;
        VoiceMenu.Observe(default);
#else
        VoiceMenu.StandaloneCategory = rows;
#endif
        _voiceRevision = revision;
        DropVoiceEvents();
    }

    internal void ReleaseVoice()
    {
        if (VoiceWindow is not { } window) return;
        try
        {
#if NWNANALOG_STANDALONE
            VoicePage = null;
            VoiceVertices = 0;
            VoiceMenu.Reset();
#else
            VoiceMenu.ReleaseStandaloneCategory();
#endif
            _voiceRevision = 0;
            DropVoiceEvents();
        }
        finally
        {
            VoiceMenu.Panel.Select = null;
            UiHost.Unregister(window);
            VoiceWindow = null;
        }
    }

    private object? VoiceStats()
    {
        if (!_checkVoice) return null;
        var panel = VoiceMenu.Panel;
        // Probe CX's actual clipped hit bands in physical window pixels.
        var first = new int[panel.Entries.Length];
        var last = new int[panel.Entries.Length];
        Array.Fill(first, -1);
        for (int y = (int)MathF.Ceiling(panel.Y); y < panel.Y + panel.H; ++y)
        {
            int row = panel.RowAt(y);
            if (row < 0) continue;
            if (first[row] < 0) first[row] = y;
            last[row] = y;
        }
        return new
        {
            window = VoiceWindow is { } registered && UiHost.Windows.Contains(registered),
            open = panel.Open, floating = panel.Floating, hidden = panel.Hidden, alpha = panel.Alpha,
            x = panel.X, y = panel.Y, w = panel.W, h = panel.H, revision = _voiceRevision,
#if NWNANALOG_STANDALONE
            vertices = VoiceVertices,
#else
            vertices = VoiceMenu.StandaloneVertices,
#endif
            hover = panel.Hover,
            rows = panel.Entries.Select((entry, i) => new
            {
                index = entry.Index, key = (int)entry.Key, text = entry.Text,
                y = first[i] < 0 ? -1 : (first[i] + last[i]) / 2
            }).ToArray()
        };
    }
}
