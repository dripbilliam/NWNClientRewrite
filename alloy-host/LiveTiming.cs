using System.Diagnostics;
using CX.Alloy;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

// Owner-thread totals for one profiled area. Collect timestamps on step and draw, build
// the diagnostic object only when Stats is requested.
internal sealed class LiveTiming
{
    private readonly VkBackend _vk;
    private long _start, _animation, _camera, _fold, _present, _presented, _window;
    private long _animationTicks, _cameraTicks, _recordTicks, _presentTicks, _endTicks, _windowTicks;
    private double _shadowPrepareMs, _timelineWaitMs, _imageWaitMs, _commandsMs, _graphicsMs, _shadowMs;
#if NWNANALOG_STANDALONE
    private double _sleepMs;
#endif
    private long _gpuFrames, _gpuIntervals, _shadowIntervals;
    private long _draws, _sets, _lists, _barriers;
    // Use the same read that supplies shadow bake. Stats serializes these
    // totals synchronously on the owning thread, outside the frame loop.
    internal Dictionary<string, double> PassTotals { get; } = new(StringComparer.Ordinal);

    internal LiveTiming(VkBackend vk)
    {
        _vk = vk;
        // The device survives area changes. Discard already banked totals without
        // waiting on outstanding GPU work or forcing a device idle.
        vk.TakeWaitMs(out _, out _);
        vk.TakeTranslateMs(out _, out _, out _, out _, out _, out _);
        vk.TakeGpuMs(out _);
        vk.TakePassMs();
    }

    internal void SceneStep(long start) => _animationTicks += Stopwatch.GetTimestamp() - start;
    internal void Begin() => _start = Stopwatch.GetTimestamp();
    internal void Animation() => _animation = Stopwatch.GetTimestamp();
    internal void Camera() => _camera = Stopwatch.GetTimestamp();
    internal void Fold() => _fold = Stopwatch.GetTimestamp();

    internal void Present() => _present = Stopwatch.GetTimestamp();

    internal void Presented()
    {
        _presented = Stopwatch.GetTimestamp();
        ++_gpuFrames;
    }

    internal void Cancel() => _vk.TimeFrame = false;
    internal void Window() => _window = Stopwatch.GetTimestamp();

    internal void Complete()
    {
        long end = Stopwatch.GetTimestamp();
        _windowTicks += (_animation - _start) + (end - _window);
        _animationTicks += _camera - _animation;
        _cameraTicks += _fold - _camera;
        // VulkanFrame acquires during recording. The driver's image wait is
        // still available separately in image_wait_ms.
        _recordTicks += _present - _fold;
        _presentTicks += _presented - _present;
        _endTicks += _window - _presented;

        // These are subsets of CPU phases above, not additional frame time.
        _shadowPrepareMs += CasterPass.LastShadowMs;
#if NWNANALOG_STANDALONE
        // The same take also reports CX's post-present low-latency wait.
        _vk.TakeWaitMs(out double timeline, out double image, out double sleep);
        _sleepMs += sleep;
        if (WorkTrace.Active) WorkTrace.Event("render.vulkan.sleepMs", value: sleep);
#else
        _vk.TakeWaitMs(out double timeline, out double image);
#endif
        _timelineWaitMs += timeline;
        _imageWaitMs += image;
        double commands = _vk.TakeTranslateMs(out var sets, out var made, out var retired, out var draws, out var lists, out var barriers);
        _commandsMs += commands;
        _sets += sets;
        _draws += draws;
        _lists += lists;
        _barriers += barriers;

        // Query pairs arrive on slot reuse and can straddle area boundaries.
        // n counts FrameTimed calls, not completed pairs. A positive interval
        // may contain several submits. Async compute is outside this estimate.
        double graphics = _vk.TakeGpuMs(out int n) * n;
        if (WorkTrace.Active)
        {
            // Reuse the detailed profiler's existing reads. Query intervals
            // can cover multiple submits and include previous presentations.
            WorkTrace.Event("render.vulkan.timelineMs", value: timeline);
            WorkTrace.Event("render.vulkan.imageMs", value: image);
            WorkTrace.Event("render.vulkan.commandsMs", value: commands);
            WorkTrace.Event("render.vulkan.sets", value: sets);
            WorkTrace.Event("render.vulkan.setsMade", value: made);
            WorkTrace.Event("render.vulkan.poolsRetired", value: retired);
            WorkTrace.Event("render.vulkan.draws", value: draws);
            WorkTrace.Event("render.vulkan.lists", value: lists);
            WorkTrace.Event("render.vulkan.barriers", value: barriers);
            WorkTrace.Event("render.vulkan.timedFrames", value: n);
            WorkTrace.Event("render.vulkan.graphicsMs", value: graphics);
        }
        if (graphics > 0)
        {
            _graphicsMs += graphics;
            ++_gpuIntervals;
        }
        foreach (var pass in _vk.TakePassMs())
        {
            if (pass.Ms <= 0) continue;
            if (WorkTrace.Active) WorkTrace.Event("render.vulkan.passMs", result: pass.Label, value: pass.Ms);
            PassTotals[pass.Label] = PassTotals.GetValueOrDefault(pass.Label) + pass.Ms;
            if (pass.Label != "shadow bake") continue;
            _shadowMs += pass.Ms;
            ++_shadowIntervals;
        }
    }

    private static double Ms(long ticks) => ticks * (1000.0 / Stopwatch.Frequency);

    internal object Snapshot() => new
    {
        animation_ms = Ms(_animationTicks), camera_ms = Ms(_cameraTicks),
        record_ms = Ms(_recordTicks),
        present_ms = Ms(_presentTicks), frame_end_ms = Ms(_endTicks), window_ms = Ms(_windowTicks),
        shadow_prepare_ms = _shadowPrepareMs, timeline_wait_ms = _timelineWaitMs,
        image_wait_ms = _imageWaitMs, vk_commands_ms = _commandsMs,
        vk_sets = _sets, vk_draws = _draws, vk_lists = _lists, vk_barriers = _barriers,
#if NWNANALOG_STANDALONE
        world_request = LiveClient.FrameDrops?.RequestSnapshot(),
        sleep_ms = _sleepMs,
#endif
        gpu_graphics_ms = _graphicsMs, gpu_shadows_ms = _shadowMs,
        gpu_frames = _gpuFrames, gpu_intervals = _gpuIntervals, gpu_shadow_intervals = _shadowIntervals
    };
}
