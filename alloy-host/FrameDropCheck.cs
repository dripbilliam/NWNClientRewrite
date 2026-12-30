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
                log.Present();
                log.Presented(new(start + Stopwatch.Frequency * ms / 1000,
                    ms >= 29 ? TimeSpan.TicksPerMillisecond : 0, utc.AddMilliseconds(ms)), number, null, null);
            }

            Frame(1, 1, 0);
            Frame(1, 2, 9);
            Frame(1, 3, 29);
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
            Frame(2, 2, 3017);
            log.Begin(2, 3, true)!.Retry();
            Frame(2, 3, 3042);
            Frame(3, 1, 4000);
            Frame(3, 2, 4121);
            Frame(3, 3, 4248);
            Frame(3, 4, 4268);
            // Shutdown must drain this last partial window.
        }
        panel.Close();
        KnobFile.Flush();
        if (File.ReadAllText(Settings.Path).Contains("framedrops.enabled", StringComparison.Ordinal))
            throw new InvalidOperationException("Default setting not restored.");
        string trace = Directory.GetFiles(logs, "frame-drops-*.jsonl").Single();
        var rows = File.ReadLines(trace).Select(line => JsonSerializer.Deserialize<JsonElement>(line)).ToArray();
        var drops = rows.Where(row => row.GetProperty("Kind").GetString() == "drop").ToArray();
        if (rows.Count(row => row.GetProperty("Kind").GetString() == "gpuAverage") != 1 ||
            drops.Length != 3 || drops[0].GetProperty("SlowFrames").GetInt32() != 2 ||
            drops[0].GetProperty("Frame").GetInt32() != 3 ||
            drops[0].GetProperty("Detail").GetProperty("intervalMs").GetDouble() != 20 ||
            drops[0].GetProperty("Detail").GetProperty("precedingMs").GetDouble() != 9 ||
            drops[0].GetProperty("Detail").GetProperty("gcPauseMs").GetDouble() != 1 ||
            drops[1].GetProperty("Generation").GetInt32() != 2 ||
            drops[1].GetProperty("SlowFrames").GetInt32() != 1 ||
            drops[1].GetProperty("Detail").GetProperty("textureRetries").GetInt32() != 1 ||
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
        gap.Move(FrameDropGap.Stage.Tick, 117 * ms, 160);
        gap.Move(FrameDropGap.Stage.Protocol, 119 * ms);
        gap.Move(FrameDropGap.Stage.Tick, 120 * ms, 160);
        gap.Move(FrameDropGap.Stage.InDraw, 123 * ms);
        var sample = JsonSerializer.SerializeToElement(gap.Snapshot(7 * TimeSpan.TicksPerMillisecond, false));
        var stages = sample.GetProperty("stagesMs");
        if (sample.GetProperty("engineUpdates").GetInt32() != 2 || sample.GetProperty("maxFps").GetInt32() != 160 ||
            !sample.GetProperty("previousFocused").GetBoolean() || sample.GetProperty("focused").GetBoolean() ||
            sample.GetProperty("threadCpuMs").GetDouble() != 7 || stages.GetProperty("BetweenTicks").GetDouble() != 115 ||
            stages.GetProperty("Tick").GetDouble() != 5 || stages.GetProperty("Protocol").GetDouble() != 1)
            throw new InvalidOperationException("Incorrect between-draw attribution.");
    }
}
#endif
