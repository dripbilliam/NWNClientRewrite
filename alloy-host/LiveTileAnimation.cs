using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int TileTime(int generation, int period, int cycle, int fixedNight, double elapsed, double duration)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation || !_area.Ready ||
                cycle is not (0 or 1) || fixedNight is not (0 or 1))
                throw new InvalidOperationException("Invalid area for tile time.");
            _area.SetTileTime(period, cycle != 0, fixedNight != 0, (float)elapsed, (float)duration);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // CNWCTile starts each enabled loop as its own additive run. A missing
    // clip is normal, including on the stock DensePerf tile with all bits set.
    internal static void StartTileLoops(int tile, int first, int second, int third)
    {
        var obj = TileBuild.AnimatedTileObject(tile);
        if (obj.IsNull) return;
        if (first != 0) Start("AnimLoop01");
        if (second != 0) Start("AnimLoop02");
        if (third != 0) Start("AnimLoop03");

        void Start(string clip)
        {
            DbAnim.GetAnimation(obj, clip, out _, out float length);
            if (length < 0) return;
            // Stock randomizes the starting phase in hundredths with a 15-bit draw.
            int steps = (int)(length * 100f);
            float offset = steps > 0 ? Random.Shared.Next(32768) % steps / 100f : 0;
            PlayClip(obj, clip, 1f, RunFlags.AddIn, offset);
        }
    }

    private string? _tilePhase;

    // Area clock edges are game inputs. CX owns the queue, interpolation,
    // simulation timestep and removal with the placement. Ambient lighting
    // changes halfway through a transition, before the animation completes.
    internal void SetTileTime(int period, bool cycle, bool fixedNight, float elapsed, float duration)
    {
        if (period is < 0 or > 4 || !float.IsFinite(elapsed) || elapsed < 0 || !float.IsFinite(duration) || duration <= 0)
            throw new InvalidDataException("Invalid area clock for tile animation.");
        bool transition = cycle && (period is 3 or 4) && elapsed < duration;
        bool night = (cycle && period == 4) || (!cycle && fixedNight) || period == 2;
        string next = transition ? (period == 3 ? "Night2Day" : "Day2Night")
            : (night ? "Night" : "Day");
        if (_tilePhase == next) return;
        int endFlags = RunFlags.AddIn | RunFlags.EndOnly;
        if (_tilePhase is "Day2Night" or "Night2Day") endFlags |= RunFlags.FadeOut;
        for (int i = 0; i < _cells; ++i)
        {
            var obj = TileBuild.AnimatedTileObject(TileBuild.At(Scene, i % _width, i / _width));
            if (obj.IsNull) continue;
            if (_tilePhase != null) PlayClip(obj, _tilePhase, 1f, endFlags, 0);
            DbAnim.GetAnimation(obj, next, out _, out float length);
            if (length < 0) continue;
            if (!transition) PlayClip(obj, next, 1f, RunFlags.AddIn, 0);
            else if (length > 0)
                PlayClip(obj, next, length / duration, RunFlags.AddIn | RunFlags.FadeOut, elapsed / duration * length);
        }
        _tilePhase = next;
    }
}
