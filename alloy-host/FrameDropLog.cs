using System.Diagnostics;
using System.Text.Json;
using System.Threading.Channels;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

// Owner-thread measurements of successful world presents. Never take/reset CX's
// GPU counters. The worker gets values and existing log strings, no engine objects.
internal sealed class FrameDropLog : IDisposable
{
    private static Knob<bool>? _enabled;
    internal static void Register() => _enabled ??= KnobGroup.Declare("framedrops", "General", "Performance",
        master: "Log frame drops", masterDefault: true, order: 108, title: "Frame diagnostics",
        masterHelp: "Log world frames taking 18 ms or longer to host-data/logs. Works during play without detailed profiling.").Master!;

    private readonly string _path;
    private readonly Channel<Entry> _queue = Channel.CreateBounded<Entry>(new BoundedChannelOptions(32)
        { SingleReader = true, SingleWriter = true, AllowSynchronousContinuations = false });
    private Task? _worker;
    private int _lost, _generation, _slow, _retries;
    private long _previous, _previousGap, _worstGap, _windowStart, _scene, _retryWork, _gcPause;
    private long _start, _textures, _prepare, _camera, _ui, _worldRequest, _present;
    private readonly FrameDropGap _gap = new();
    private long _gapCpu;
    private int _over100;
    private readonly Coverage _all = new(), _focused = new();
    private long _lastFrame;
    private DateTime _lastUtc;
    private Entry _worst;
    private bool _active;
    private volatile bool _failed;

    private readonly record struct Entry(DateTime Utc, int Generation, long Frame, string Kind, object? Detail,
        int SlowFrames = 0, int QueueLosses = 0, int AtLeast100Ms = 0);

    internal FrameDropLog(string logs) => _path = Path.Combine(logs,
        $"frame-drops-{DateTime.UtcNow:yyyyMMdd-HHmmss-fff}-{Environment.ProcessId}.jsonl");

    internal FrameDropLog? Begin(int generation, long frame, bool world)
    {
        if (!world || _failed || _enabled?.V != true) { Reset(); return null; }
        if (generation != _generation) Reset();
        if (!_active)
        {
            _active = true;
            _generation = generation;
            _worker ??= Task.Run(WriteAsync);
            Enqueue(new(DateTime.UtcNow, generation, frame, "start", null));
        }
        _start = Stopwatch.GetTimestamp();
        if (_previous != 0)
        {
            _gap.Move(FrameDropGap.Stage.InDraw, _start);
            _gapCpu = FrameDropGap.ThreadTime();
        }
        return this;
    }

    internal bool Mark(FrameDropGap.Stage stage, int limit = -1)
    {
        if (!_active || _previous == 0 || _enabled?.V != true) return false;
        _gap.Move(stage, Stopwatch.GetTimestamp(), limit);
        return true;
    }

    internal long SceneStart() => _active ? Stopwatch.GetTimestamp() : 0;
    internal void SceneEnd(long start) { if (start != 0) _scene += Stopwatch.GetTimestamp() - start; }
    internal void Textures() => _textures = Stopwatch.GetTimestamp();
    internal void Retry()
    {
        _retries++;
        _retryWork += Stopwatch.GetTimestamp() - _start;
        Mark(FrameDropGap.Stage.AfterDraw);
    }
    internal void Prepare() => _prepare = Stopwatch.GetTimestamp();
    internal void Camera() => _camera = Stopwatch.GetTimestamp();
    internal void Ui() => _ui = Stopwatch.GetTimestamp();
    internal void WorldRequest() => _worldRequest = Stopwatch.GetTimestamp();
    internal void Present() => _present = Stopwatch.GetTimestamp();

    internal void Observe(string message, long frame)
    {
        if (!_active || !message.StartsWith("VulkanFrame: [", StringComparison.Ordinal)) return;
        // These are periodic multi-frame averages, sometimes covering a previous area.
        if ((message.StartsWith("VulkanFrame: [vkgpu]", StringComparison.Ordinal) &&
            message.Contains(" ms GPU per frame over ", StringComparison.Ordinal)) ||
            message.StartsWith("VulkanFrame: [vkpass]", StringComparison.Ordinal))
            Enqueue(new(DateTime.UtcNow, _generation, frame, "gpuAverage", message));
        else if (message.StartsWith("VulkanFrame: [slow]", StringComparison.Ordinal))
            Enqueue(new(DateTime.UtcNow, _generation, frame, "alloySlow", message));
    }

    private static double Ms(long ticks) => Math.Round(ticks * 1000.0 / Stopwatch.Frequency, 3);
    private static bool Slow(long ticks) => ticks * 1000 >= 18 * Stopwatch.Frequency;
    private static bool AtLeast100Ms(long ticks) => ticks * 10 >= Stopwatch.Frequency;

    // Count even fast intervals so a run with no incidents still shows the
    // workload it exercised. Only the periodic summary allocates a record.
    private sealed class Coverage
    {
        internal long Ticks;
        private long _worst;
        private int _count, _slow, _long, _tokens, _overrides, _catalogs, _reloads;
        private readonly long[] _stages = new long[(int)FrameDropGap.Stage.InDraw];
        private long _thread, _request, _queue, _scene, _gc, _present, _poses, _models, _entries, _voices, _actors;
        private int _cpuSamples, _actorSamples, _multipleUpdates, _updates;

        internal void Add(long ticks, FrameDropLog owner, long cpu, Stamp stamp, LiveArea? area)
        {
            var gap = owner._gap;
            // ActorCount walks the body table to exclude world items. Sample
            // it sparsely, keeping the per-frame counts constant time.
            if (area != null && (_count & 63) == 0)
            {
                _actors += area.ActorCount;
                ++_actorSamples;
            }
            _poses += area?.PoseOwners ?? 0;
            _models += area?.EffectCount ?? 0;
            _entries += gap.EffectEntries;
            _voices += gap.Voices;
            _updates += gap.Updates;
            if (gap.Updates > 1) ++_multipleUpdates;
            if (cpu >= 0) { _thread += cpu; ++_cpuSamples; }
            _request += owner._present - owner._ui;
            _queue += owner._worldRequest - owner._ui;
            _scene += owner._scene;
            _gc += stamp.PauseTicks - owner._gcPause;
            _present += stamp.Tick - owner._present;
            gap.Accumulate(_stages);
            Ticks += ticks;
            _worst = Math.Max(_worst, ticks);
            ++_count;
            if (Slow(ticks)) ++_slow;
            if (AtLeast100Ms(ticks)) ++_long;
            _tokens += gap.Tokens;
            _overrides += gap.Overrides;
            _catalogs += gap.Catalogs;
            _reloads += gap.Reloads;
        }

        private double? Mean(long value) => _count == 0 ? null : Math.Round((double)value / _count, 3);
        private double? MeanMs(long ticks) => _count == 0 ? null : Math.Round(ticks * 1000.0 / Stopwatch.Frequency / _count, 3);

        internal object Snapshot() => new
        {
            intervals = _count, elapsedMs = Ms(Ticks), slowFrames = _slow, atLeast100Ms = _long, worstMs = Ms(_worst),
            customTokens = _tokens, tlkOverrides = _overrides, spellCatalogs = _catalogs, spellReloads = _reloads,
            engineUpdates = _updates, multipleUpdates = _multipleUpdates,
            actorSamples = _actorSamples, meanActors = _actorSamples == 0 ? (double?)null : Math.Round((double)_actors / _actorSamples, 2),
            meanPoseOwners = Mean(_poses), meanEffectModels = Mean(_models), meanEffectEntries = Mean(_entries), meanVoices = Mean(_voices),
            meanThreadCpuMs = _cpuSamples == 0 ? (double?)null : Math.Round(_thread / (double)TimeSpan.TicksPerMillisecond / _cpuSamples, 3),
            meanUiAndRequestMs = MeanMs(_request), meanPresentMs = MeanMs(_present),
            meanUiQueueMs = MeanMs(_queue), meanWorldRequestMs = MeanMs(_request - _queue),
            meanSceneWithinGapMs = MeanMs(_scene),
            meanGcPauseMs = _count == 0 ? (double?)null : Math.Round(_gc / (double)TimeSpan.TicksPerMillisecond / _count, 3),
            meanStagesMs = FrameDropGap.StageTimes(_stages, _count)
        };

        internal void Clear()
        {
            Array.Clear(_stages);
            _scene = _queue = _gc = 0;
            Ticks = _worst = _thread = _request = _present = _poses = _models = _entries = _voices = _actors = 0;
            _count = _slow = _long = _tokens = _overrides = _catalogs = _reloads = 0;
            _cpuSamples = _actorSamples = _multipleUpdates = _updates = 0;
        }
    }

    private void FlushCoverage()
    {
        if (_all.Ticks == 0) return;
        Enqueue(new(_lastUtc, _generation, _lastFrame, "coverage",
            new { all = _all.Snapshot(), focused = _focused.Snapshot() }));
        _all.Clear();
        _focused.Clear();
    }

    // Keep the pause counter on the same boundary as the interval. PostPresent
    // callbacks and window validation are part of the next interval.
    internal readonly record struct Stamp(long Tick, long PauseTicks, DateTime Utc, long Cpu = -1, bool? Focused = null)
    {
        internal static Stamp Now(bool? focused) => new(Stopwatch.GetTimestamp(), GC.GetTotalPauseDuration().Ticks,
            DateTime.UtcNow, FrameDropGap.ThreadTime(), focused);
    }

    internal void Presented(Stamp stamp, long frame, LiveArea? area, VkBackend? vk)
    {
        if (_enabled?.V != true) { Reset(); return; }
        var (end, pause, utc, cpu, focused) = stamp;
        long gap = end - _previous;
        if (_slow > 0 && end - _windowStart >= Stopwatch.Frequency) Flush();
        if (_previous != 0 && Slow(gap))
        {
            if (_slow++ == 0) _windowStart = end;
            if (AtLeast100Ms(gap)) _over100++;
            if (gap > _worstGap)
            {
                _worstGap = gap;
                _worst = new(utc, _generation, frame, "drop", new
                {
                    intervalMs = Ms(gap), precedingMs = _previousGap == 0 ? (double?)null : Ms(_previousGap),
                    betweenDrawsMs = Ms(_start - _previous), sceneWithinGapMs = Ms(_scene),
                    betweenDraws = _gap.Snapshot(_gapCpu, focused),
                    textureRetries = _retries, retryWorkWithinGapMs = Ms(_retryWork),
                    surfaceMs = Ms(_textures - _start), inputsAndTexturesMs = Ms(_prepare - _textures),
                    prepareMs = Ms(_camera - _prepare), cameraMs = Ms(_ui - _camera),
                    uiAndRequestMs = Ms(_present - _ui), presentMs = Ms(end - _present),
                    uiQueueMs = Ms(_worldRequest - _ui), worldRequestMs = Ms(_present - _worldRequest),
                    gcPauseMs = (pause - _gcPause) / (double)TimeSpan.TicksPerMillisecond,
                    lastSubmitCpuMs = Submit(vk), presents = vk?.Presents,
                    props = area?.PropCount, poseOwners = area?.PoseOwners, effects = area?.EffectCount, lamps = area?.Lamps
                });
            }
        }
        if (_previous != 0)
        {
            _lastFrame = frame;
            _lastUtc = utc;
            long thread = _gap.ThreadTicks(cpu);
            _all.Add(gap, this, thread, stamp, area);
            if (focused == true && _gap.WasFocused)
                _focused.Add(gap, this, thread, stamp, area);
            if (_all.Ticks >= 10 * Stopwatch.Frequency) FlushCoverage();
        }
        _gap.Start(end, cpu, focused);
        _previousGap = _previous == 0 ? 0 : gap;
        _previous = end;
        _gcPause = pause;
        _retries = 0;
        _retryWork = _scene = 0;
    }

    private static object? Submit(VkBackend? vk)
    {
#if NWNANALOG_STANDALONE
        if (vk != null)
        {
            var t = vk.LastSubmitTicks;
            return new { held = Ms(t.SubmitHeld), slot = Ms(t.Slot), swap = Ms(t.SwapOpt),
                flush = Ms(t.Flush), beginOther = Ms(t.BeginOther), body = Ms(t.Body),
                trim = Ms(t.Trim), finish = Ms(t.Finish) };
        }
#endif
        return null;
    }

    private void Flush()
    {
        if (_slow != 0) Enqueue(_worst with { SlowFrames = _slow, AtLeast100Ms = _over100 });
        _slow = _over100 = 0;
        _worstGap = 0;
        _worst = default;
    }

    internal void Reset()
    {
        if (!_active) return;
        Flush();
        FlushCoverage();
        _active = false;
        _previous = _previousGap = _scene = _retryWork = 0;
        _retries = 0;
    }

    private void Enqueue(Entry entry)
    {
        if (_queue.Writer.TryWrite(entry with { QueueLosses = _lost })) _lost = 0;
        else _lost++;
    }

    private async Task WriteAsync()
    {
        try
        {
            await using var file = new FileStream(_path, FileMode.CreateNew, FileAccess.Write, FileShare.ReadWrite);
            await using var writer = new StreamWriter(file) { AutoFlush = true };
            await foreach (var entry in _queue.Reader.ReadAllAsync())
            {
                if (file.Position >= 8 * 1024 * 1024)
                {
                    // Keep the latest segment of a very long session.
                    file.SetLength(0);
                    file.Position = 0;
                }
                await writer.WriteLineAsync(JsonSerializer.Serialize(entry));
            }
        }
        catch (Exception error)
        {
            _failed = true;
            Console.Error.WriteLine($"Frame drop logging stopped: {error.Message}");
        }
    }

    public void Dispose()
    {
        Reset();
        _queue.Writer.TryComplete();
        _worker?.Wait(TimeSpan.FromSeconds(2));
    }
}
