using System.Diagnostics;
using CX.Alloy;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

// Owner-thread totals for one profiled area. Collect timestamps in Draw, build
// the diagnostic object only when Stats is requested.
internal sealed class LiveTiming
{
    private readonly VkBackend _vk;
    private long _start, _animation, _camera, _fold, _acquire, _record, _present, _presented, _window;
    private long _animationTicks, _cameraTicks, _acquireTicks, _recordTicks, _presentTicks, _endTicks, _windowTicks;
    private double _shadowPrepareMs, _timelineWaitMs, _imageWaitMs, _commandsMs, _graphicsMs, _shadowMs;
    private long _gpuFrames, _gpuIntervals, _shadowIntervals;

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

    internal void Begin() => _start = Stopwatch.GetTimestamp();
    internal void Animation() => _animation = Stopwatch.GetTimestamp();
    internal void Camera() => _camera = Stopwatch.GetTimestamp();
    internal void Fold() => _fold = Stopwatch.GetTimestamp();
    internal void Acquire() => _acquire = Stopwatch.GetTimestamp();

    internal void Record()
    {
        // The world may submit graphics work before HoldForPresent.
        _vk.TimeFrame = true;
        _record = Stopwatch.GetTimestamp();
    }

    internal void Present() => _present = Stopwatch.GetTimestamp();

    internal void Presented()
    {
        _presented = Stopwatch.GetTimestamp();
        _vk.FrameTimed();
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
        _acquireTicks += _record - _acquire;
        _recordTicks += (_acquire - _fold) + (_present - _record);
        _presentTicks += _presented - _present;
        _endTicks += _window - _presented;

        // These are subsets of CPU phases above, not additional frame time.
        _shadowPrepareMs += CasterPass.LastShadowMs;
        _vk.TakeWaitMs(out double timeline, out double image);
        _timelineWaitMs += timeline;
        _imageWaitMs += image;
        _commandsMs += _vk.TakeTranslateMs(out _, out _, out _, out _, out _, out _);

        // Query pairs arrive on slot reuse and can straddle area boundaries.
        // n counts FrameTimed calls, not completed pairs. A positive interval
        // may contain several submits. Async compute is outside this estimate.
        double graphics = _vk.TakeGpuMs(out int n) * n;
        if (graphics > 0)
        {
            _graphicsMs += graphics;
            ++_gpuIntervals;
        }
        foreach (var pass in _vk.TakePassMs())
        {
            if (pass.Label != "shadow bake" || pass.Ms <= 0) continue;
            _shadowMs += pass.Ms;
            ++_shadowIntervals;
        }
    }

    private static double Ms(long ticks) => ticks * (1000.0 / Stopwatch.Frequency);

    internal object Snapshot() => new
    {
        animation_ms = Ms(_animationTicks), camera_ms = Ms(_cameraTicks),
        acquire_ms = Ms(_acquireTicks), record_ms = Ms(_recordTicks),
        present_ms = Ms(_presentTicks), frame_end_ms = Ms(_endTicks), window_ms = Ms(_windowTicks),
        shadow_prepare_ms = _shadowPrepareMs, timeline_wait_ms = _timelineWaitMs,
        image_wait_ms = _imageWaitMs, vk_commands_ms = _commandsMs,
        gpu_graphics_ms = _graphicsMs, gpu_shadows_ms = _shadowMs,
        gpu_frames = _gpuFrames, gpu_intervals = _gpuIntervals, gpu_shadow_intervals = _shadowIntervals
    };
}
