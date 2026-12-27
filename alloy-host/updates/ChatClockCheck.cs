using System.Text;
using System.Text.Json;
using CX.Services.Chat;
using CX.Services.Chat.Core;
using CX.Services.Chat.Render;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class ChatClockCheck
{
    private static ChatLine Sample(string marker, Action present)
    {
        ChatService.EchoLocal(marker);
        present();
        var lines = WindowRenderer.RingScratch(ChatService.LineCount);
        return lines.Single(l => l?.RawText == marker);
    }

    internal static void Run(ChatConnection input, Action present)
    {
        string path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".clock";
        var samples = JsonSerializer.Deserialize<int[][]>(File.ReadAllBytes(path))!;
        if (samples.Length != 3 || samples[1][0] != 23 || samples[2][0] != 0)
            throw new InvalidDataException("Missing clock-only module updates.");
        if (Sample("Before module time", present).GameTime.Valid)
            throw new InvalidDataException("Chat retained the previous connection's clock.");
        RefuseRetired(new ChatConnection());

        var window = ChatService.MainWindow!;
        var source = window.TimeSource;
        var format = window.TimeFormat;
        var component = new TimestampComponent();
        string Display(ChatLine line)
        {
            var runes = new List<Rune>();
            var colors = new List<uint>();
            component.Contribute(window, line, runes, colors);
            return string.Concat(runes);
        }
        try
        {
            window.TimeSource = TsSource.Game;
            window.TimeFormat = TsFormat.HourMinSec;
            ChatLine? first = null;
            string? initial = null;
            for (int i = 0; i < samples.Length; ++i)
            {
                int hour = samples[i][0], rate = samples[i][1];
                ChatService.SetStandaloneClock(input, hour, rate);
                // The line is queued before a draw, as in cx_chat.sync.
                var early = Sample($"Module clock {i}", present);
                if (!early.GameTime.Valid || early.GameTime.Hour != hour ||
                    !Display(early).StartsWith($"[{hour:D2}:", StringComparison.Ordinal))
                    throw new InvalidDataException("CX did not timestamp the pending line with the server hour.");
                if (i == 0)
                {
                    first = early;
                    initial = Display(early);
                    // Let the native interpolator cross a second before the same-hour update.
                    Thread.Sleep(125);
                }
                ChatService.SetStandaloneClock(input, hour, rate);
                present();
                var late = Sample($"After clock frame {i}", present);
                if (!late.GameTime.Valid || late.GameTime.Hour != hour ||
                    (i == 0 && late.GameTime.Minute == 0 && late.GameTime.Second == 0) ||
                    Display(first!) != initial)
                    throw new InvalidDataException("Chat changed an old stamp or forgot the clock at draw.");
            }
            foreach (int unknown in new[] { -1, 24 })
            {
                ChatService.SetStandaloneClock(input, unknown, 0);
                if (Sample($"Missing time {unknown}", present).GameTime.Valid)
                    throw new InvalidDataException("Unknown module hour retained the last valid stamp.");
            }
            ChatService.SetStandaloneClock(input, samples[2][0], samples[2][1]);
        }
        finally
        {
            window.TimeSource = source;
            window.TimeFormat = format;
        }
    }

    internal static void RefuseRetired(ChatConnection input)
    {
        try { ChatService.SetStandaloneClock(input, 12, 2); }
        catch (InvalidOperationException e) when (e.Message == "Retired chat clock.") { return; }
        throw new InvalidDataException("An unrelated or retired chat session wrote the clock.");
    }

    internal static void Returned(Action present)
    {
        var line = Sample("Returned module time", present);
        if (!line.GameTime.Valid || line.GameTime.Hour != 0)
            throw new InvalidDataException("Same-module travel lost midnight.");
        Console.WriteLine("CX chat module hours=3 early=3 drawn=3 midnight=retained stale=refused invalid=2 history=stable");
    }
}