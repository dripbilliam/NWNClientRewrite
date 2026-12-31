#if NWNANALOG_STANDALONE
using System.Diagnostics;
using System.Text.Json;
using CX.Framework;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal static class FrameDropCheck
{
    // Program creates an isolated profile for this process. No display or game needed.
    internal static string Run()
    {
        FrameDropLog.Register();
        FrameDropLog.Register();
        if (KnobGroup.Find("framedrops.enabled") is not Knob<bool> knob || !knob.V ||
            knob.EffectiveCategory != "General" || knob.EffectiveSubmenu != "Performance")
            throw new InvalidOperationException("Missing frame drop control.");
        var logs = Path.GetDirectoryName(Settings.Path)!;
        WorkTraceSettings.Register(logs, true);
        WorkTraceSettings.Register(logs, true);
        if (KnobGroup.Find("worktrace.mode") is not Knob<int> mode || mode.V != 0 ||
            mode.EffectiveCategory != "General" || mode.EffectiveSubmenu != "Performance" ||
            KnobGroup.Find("worktrace.entity") is not Knob<string> id ||
            KnobGroup.Find("worktrace.threshold") is not Knob<int> threshold || threshold.V != 20)
            throw new InvalidOperationException("Missing work capture controls.");
        mode.SetTransient(3);
        id.SetTransient("invalid");
        WorkTraceSettings.Tick(1);
        if (WorkTrace.Active) throw new InvalidOperationException("Invalid ID started capture.");
        id.SetTransient("0x2a");
        WorkTraceSettings.Tick(1);
        if (!WorkTrace.Detailed) throw new InvalidOperationException("Entity mode did not start.");
        WorkTrace.Event("test", 42);
        mode.SetTransient(0);
        id.SetTransient("");
        WorkTraceSettings.Tick(1);
        if (WorkTrace.Active) throw new InvalidOperationException("Work capture did not stop.");
        CheckGap();
        KnobFile.BootEnded(null);
        var panel = new KnobPanel();
        panel.OpenAt(1280, 800, 16, null, null);
        panel.Show(knob.Group);
        void Toggle(bool expected)
        {
            var row = panel.Rows.Single(r => r.K == knob && r.Text == "Log frame drops");
            panel.BoxRect(row, panel.RowTop(row), out float x0, out float x1, out float y0, out float y1);
            panel.MouseDown((x0 + x1) / 2, (y0 + y1) / 2);
            panel.MouseUp();
            if (knob.V != expected) throw new InvalidOperationException("Alloy did not apply the panel edit.");
        }
        Toggle(false);
        KnobFile.Flush();
        if (!File.ReadAllText(Settings.Path).Contains("framedrops.enabled", StringComparison.Ordinal))
            throw new InvalidOperationException("Disabled setting not persisted.");
        using (var log = new FrameDropLog(logs))
        {
            if (log.Begin(1, 1, true) != null || Directory.GetFiles(logs, "frame-drops-*.jsonl").Length != 0)
                throw new InvalidOperationException("Disabled logging created a trace.");
            Toggle(true);
            long start = Stopwatch.GetTimestamp();
            var utc = DateTime.UtcNow;
            void Frame(int generation, int number, int ms)
            {
                if (log.Begin(generation, number, true) != log) throw new InvalidOperationException();
                log.Textures();
                log.Prepare();
                log.Camera();
                log.Ui();
                log.WorldRequest();
                log.Present();
                log.Presented(new(start + Stopwatch.Frequency * ms / 1000,
                    ms >= 29 ? TimeSpan.TicksPerMillisecond : 0, utc.AddMilliseconds(ms), Focused: number != 4), number, null, null);
            }

            Frame(1, 1, 0);
            log.Mark(FrameDropGap.Stage.CustomToken);
            Frame(1, 2, 9);
            Frame(1, 3, 29);
            log.Mark(FrameDropGap.Stage.SpellReload);
            Frame(1, 4, 47);
            log.Observe("VulkanFrame: [vkgpu] 5.20 ms GPU per frame over 300 frames", 4);
            log.Observe("VulkanFrame: [vkgpu] translation by op", 4);
            Toggle(false);
            if (log.Begin(1, 5, true) != null) throw new InvalidOperationException("Still collecting.");
            Toggle(true);
            Frame(1, 6, 1000);
            if (log.Begin(1, 7, false) != null) throw new InvalidOperationException("Collected during loading.");
            Frame(1, 8, 2000);
            Frame(2, 1, 3000);
            log.Begin(2, 2, true)!.TextureBlocked(FrameDropLog.TextureWait.Program);
            log.Retry();
            Frame(2, 2, 3017);
            log.Begin(2, 3, true)!.TextureBlocked(FrameDropLog.TextureWait.NonWorld);
            log.Retry();
            log.Begin(2, 3, true)!.Retry();
            Frame(2, 3, 3042);
            Frame(4, 1, 3100);
            for (int i = 1; i <= 1000; ++i)
            {
                log.Mark(FrameDropGap.Stage.Tick, 160);
                log.Mark(FrameDropGap.Stage.EffectVisuals, 37);
                log.Mark(FrameDropGap.Stage.AfterWorld);
                Frame(4, i + 1, 3100 + i * 10 - (i % 2) * 2);
            }
            Frame(3, 1, 14000);
            Frame(3, 2, 14121);
            Frame(3, 3, 14248);
            Frame(3, 4, 14268);
            // Shutdown must drain this last partial window.
        }
        panel.Close();
        KnobFile.Flush();
        if (File.ReadAllText(Settings.Path).Contains("framedrops.enabled", StringComparison.Ordinal))
            throw new InvalidOperationException("Default setting not restored.");
        string trace = Directory.GetFiles(logs, "frame-drops-*.jsonl").Single();
        var rows = File.ReadLines(trace).Select(line => JsonSerializer.Deserialize<JsonElement>(line)).ToArray();
        var drops = rows.Where(row => row.GetProperty("Kind").GetString() == "drop").ToArray();
        var coverage = rows.Where(row => row.GetProperty("Kind").GetString() == "coverage")
            .Select(row => row.GetProperty("Detail")).ToArray();
        if (coverage.Length != 4 || coverage[0].GetProperty("all").GetProperty("intervals").GetInt32() != 3 ||
            coverage[0].GetProperty("all").GetProperty("spellReloads").GetInt32() != 1 ||
            coverage[0].GetProperty("focused").GetProperty("spellReloads").GetInt32() != 0 ||
            coverage[0].GetProperty("focused").GetProperty("customTokens").GetInt32() != 1 ||
            coverage[0].GetProperty("focused").GetProperty("slowFrames").GetInt32() != 1 ||
            coverage[0].GetProperty("focused").GetProperty("meanGcPauseMs").GetDouble() != 0.5 ||
            coverage[0].GetProperty("all").GetProperty("meanGcPauseMs").GetDouble() != 0.333 ||
            coverage[1].GetProperty("all").GetProperty("meanGcPauseMs").GetDouble() != 0 ||
            coverage[2].GetProperty("all").GetProperty("meanUiQueueMs").GetDouble() < 0 ||
            coverage[2].GetProperty("all").GetProperty("meanWorldRequestMs").GetDouble() < 0 ||
            coverage[2].GetProperty("all").GetProperty("meanSceneWithinGapMs").GetDouble() != 0 ||
            coverage[1].GetProperty("all").GetProperty("customTokens").GetInt32() != 0 ||
            coverage[2].GetProperty("focused").GetProperty("intervals").GetInt32() != 998 ||
            coverage[2].GetProperty("all").GetProperty("elapsedMs").GetDouble() != 10000 ||
            coverage[1].GetProperty("focused").GetProperty("textureRetries").GetInt32() != 3 ||
            coverage[1].GetProperty("focused").GetProperty("programWaits").GetInt32() != 1 ||
            coverage[1].GetProperty("all").GetProperty("nonWorldWaits").GetInt32() != 1 ||
            coverage[2].GetProperty("all").GetProperty("textureRetries").GetInt32() != 0 ||
            coverage[2].GetProperty("all").GetProperty("engineUpdates").GetInt32() != 1000 ||
            coverage[2].GetProperty("all").GetProperty("meanEffectEntries").GetDouble() != 37 ||
            coverage[2].GetProperty("all").GetProperty("slowFrames").GetInt32() != 0 ||
            coverage[3].GetProperty("all").GetProperty("meanEffectEntries").GetDouble() != 0 ||
            coverage[3].GetProperty("all").GetProperty("atLeast100Ms").GetInt32() != 2 ||
            coverage[3].GetProperty("all").GetProperty("worstMs").GetDouble() != 127)
            throw new InvalidOperationException($"Incorrect exposure or focus boundaries: {trace}");
        if (rows.Count(row => row.GetProperty("Kind").GetString() == "gpuAverage") != 1 ||
            drops.Length != 3 || drops[0].GetProperty("SlowFrames").GetInt32() != 2 ||
            drops[0].GetProperty("Frame").GetInt32() != 3 ||
            drops[0].GetProperty("Detail").GetProperty("intervalMs").GetDouble() != 20 ||
            drops[0].GetProperty("Detail").GetProperty("precedingMs").GetDouble() != 9 ||
            drops[0].GetProperty("Detail").GetProperty("gcPauseMs").GetDouble() != 1 ||
            drops[1].GetProperty("Generation").GetInt32() != 2 ||
            drops[1].GetProperty("SlowFrames").GetInt32() != 1 ||
            drops[1].GetProperty("Detail").GetProperty("textureRetries").GetInt32() != 2 ||
            drops[1].GetProperty("Detail").GetProperty("programWaits").GetInt32() != 0 ||
            drops[1].GetProperty("Detail").GetProperty("nonWorldWaits").GetInt32() != 1 ||
            drops[2].GetProperty("AtLeast100Ms").GetInt32() != 2 ||
            drops[2].GetProperty("SlowFrames").GetInt32() != 3 ||
            drops[2].GetProperty("Detail").GetProperty("intervalMs").GetDouble() != 127)
            throw new InvalidOperationException($"Unexpected frame drop trace: {trace}");
        return $"Alloy frame drop logging passed: {trace}";
    }

    private static void CheckGap()
    {
        var gap = new FrameDropGap();
        long ms = Stopwatch.Frequency / 1000;
        gap.Start(ms, 0, true);
        gap.Move(FrameDropGap.Stage.BetweenTicks, 2 * ms);
        gap.Move(FrameDropGap.Stage.PreDrawToTick, 93 * ms);
        gap.Move(FrameDropGap.Stage.Tick, 117 * ms, 160);
        gap.Move(FrameDropGap.Stage.Protocol, 119 * ms);
        gap.Move(FrameDropGap.Stage.CustomToken, 119 * ms);
        gap.Move(FrameDropGap.Stage.CustomToken, 119 * ms);
        gap.Move(FrameDropGap.Stage.TlkOverrides, 119 * ms);
        gap.Move(FrameDropGap.Stage.Tick, 120 * ms, 160);
        gap.Move(FrameDropGap.Stage.Spellbook, 123 * ms);
        gap.Move(FrameDropGap.Stage.SpellReload, 124 * ms);
        gap.Move(FrameDropGap.Stage.SpellPlayer, 229 * ms);
        gap.Move(FrameDropGap.Stage.Spellbook, 231 * ms);
        gap.Move(FrameDropGap.Stage.InDraw, 232 * ms);
        var sample = JsonSerializer.SerializeToElement(gap.Snapshot(7 * TimeSpan.TicksPerMillisecond, false));
        var stages = sample.GetProperty("stagesMs");
        if (sample.GetProperty("engineUpdates").GetInt32() != 2 || sample.GetProperty("maxFps").GetInt32() != 160 ||
            !sample.GetProperty("previousFocused").GetBoolean() || sample.GetProperty("focused").GetBoolean() ||
            sample.GetProperty("threadCpuMs").GetDouble() != 7 || stages.GetProperty("BetweenTicks").GetDouble() != 91 ||
            stages.GetProperty("PreDrawToTick").GetDouble() != 24 ||
            stages.GetProperty("Tick").GetDouble() != 5 || stages.GetProperty("Protocol").GetDouble() != 1 ||
            stages.GetProperty("Spellbook").GetDouble() != 2 || stages.GetProperty("SpellReload").GetDouble() != 105 ||
            stages.GetProperty("SpellPlayer").GetDouble() != 2 || sample.GetProperty("customTokens").GetInt32() != 2 ||
            sample.GetProperty("tlkOverrides").GetInt32() != 1)
            throw new InvalidOperationException("Incorrect between-draw attribution.");
        gap.Start(233 * ms, 0, true);
        sample = JsonSerializer.SerializeToElement(gap.Snapshot(0, true));
        if (sample.GetProperty("customTokens").GetInt32() != 0 || sample.GetProperty("tlkOverrides").GetInt32() != 0 ||
            sample.GetProperty("stagesMs").TryGetProperty("SpellReload", out _))
            throw new InvalidOperationException("Frame markers survived the presentation boundary.");

        var totals = new long[(int)FrameDropGap.Stage.InDraw];
        for (int i = 0; i < 2; ++i)
        {
            gap.Start(ms, 0, true);
            gap.Move(FrameDropGap.Stage.AfterWorld, 2 * ms);
            gap.Move(FrameDropGap.Stage.EffectEvents, 3 * ms);
            if (i != 0) gap.Move(FrameDropGap.Stage.EffectVisuals, 4 * ms, 37);
            gap.Move(FrameDropGap.Stage.AfterWorld, (4 + 2 * i) * ms);
            gap.Move(FrameDropGap.Stage.InDraw, (5 + 2 * i) * ms);
            gap.Accumulate(totals);
        }
        var means = FrameDropGap.StageTimes(totals, 2);
        if (means["AfterWorld"] != 2 || means["EffectEvents"] != 1 || means["EffectVisuals"] != 1)
            throw new InvalidOperationException("Incorrect stage attribution across early returns.");
    }
}
#endif
