using System.Diagnostics;
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// One timeline from the last world Present to the next DrawWithDrive.
// The game thread supplies boundaries. All measurements use the host's clock.
internal sealed class FrameDropGap
{
    // Values before AfterDraw match the identifiers in tools/alloy/frame_drop.gd.
    internal enum Stage
    {
        Tick, Protocol, Session, Observation, BeforeWorld, World, AfterWorld,
        Presenter, Environment, Actors, Effects, Hud, BetweenTicks,
        Nui, Party, Actions, Inventory, Quickbar, Spellbook, SpellCatalog,
        SpellReload, SpellPlayer, Interaction, Map, Panels, CustomToken, TlkOverrides,
        Motion, PoseInputs, Combat, FinishMotion, EffectEvents, EffectSources,
        EffectRecords, EffectVisuals, Projectiles, WorldAudio, AreaEnvironment, ModelReference,
        PreDrawToTick, AfterDraw, AfterPresent, InDraw
    }

    private readonly long[] _ticks = new long[(int)Stage.InDraw];
    private long _since, _cpu;
    private Stage _stage;
    private int _updates, _limit;
    private bool? _foreground;
    internal bool WasFocused => _foreground == true;
    internal int Tokens { get; private set; }
    internal int Overrides { get; private set; }
    internal int Catalogs { get; private set; }
    internal int Reloads { get; private set; }
    internal int Updates => _updates;
    internal int EffectEntries { get; private set; }
    internal int Voices { get; private set; }
    internal long ThreadTicks(long cpu) => _cpu < 0 || cpu < _cpu ? -1 : cpu - _cpu;

    [DllImport("kernel32.dll")]
    private static extern nint GetCurrentThread();

    [DllImport("kernel32.dll")]
    private static extern int GetThreadTimes(nint thread, out long created, out long exited, out long kernel, out long user);

    // A coarse OS counter. A long gap with very little thread CPU suggests a
    // wait or descheduling. Do not infer an exact wait duration from this.
    internal static long ThreadTime() =>
        GetThreadTimes(GetCurrentThread(), out _, out _, out long kernel, out long user) != 0 ? kernel + user : -1;

    internal void Start(long stamp, long cpu, bool? foreground)
    {
        Array.Clear(_ticks);
        _stage = Stage.AfterPresent;
        _since = stamp;
        _foreground = foreground;
        _cpu = cpu;
        _updates = Tokens = Overrides = Catalogs = Reloads = 0;
        EffectEntries = Voices = 0;
        _limit = -1;
    }

    internal void Move(Stage next, long now, int limit = -1)
    {
        // Receipt counts are independent of which stage is processing input.
        if (next == Stage.CustomToken) { ++Tokens; return; }
        if (next == Stage.TlkOverrides) { ++Overrides; return; }
        if (next == Stage.SpellCatalog) ++Catalogs;
        if (next == Stage.SpellReload) ++Reloads;
        if (next == Stage.EffectVisuals) EffectEntries = Math.Max(0, limit);
        if (next == Stage.WorldAudio) Voices = Math.Max(0, limit);
        if (_stage != Stage.InDraw) _ticks[(int)_stage] += now - _since;
        if (next == Stage.Tick)
        {
            _limit = limit;
            ++_updates;
        }
        _stage = next;
        _since = now;
    }

    internal void Accumulate(long[] totals)
    {
        for (int i = 0; i < _ticks.Length; ++i) totals[i] += _ticks[i];
    }

    internal static Dictionary<string, double> StageTimes(long[] ticks, int intervals)
    {
        var stages = new Dictionary<string, double>();
        for (int i = 0; i < ticks.Length; ++i)
            if (ticks[i] > 0) stages[((Stage)i).ToString()] = Math.Round(ticks[i] * 1000.0 / Stopwatch.Frequency / intervals, 3);
        return stages;
    }

    internal object Snapshot(long cpu, bool? foreground)
    {
        return new
        {
            previousFocused = _foreground, focused = foreground, engineUpdates = _updates,
            customTokens = Tokens, tlkOverrides = Overrides,
            effectEntries = EffectEntries, voices = Voices,
            maxFps = _limit >= 0 ? _limit : (int?)null,
            threadCpuMs = _cpu < 0 || cpu < _cpu ? (double?)null : (cpu - _cpu) / (double)TimeSpan.TicksPerMillisecond,
            stagesMs = StageTimes(_ticks, 1)
        };
    }
}

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int FrameDropStage(int stage, int limit)
    {
        if (FrameDrops == null || (uint)stage >= (uint)FrameDropGap.Stage.AfterDraw) return 0;
        return FrameDrops.Mark((FrameDropGap.Stage)stage, limit) ? 1 : 0;
    }
}
