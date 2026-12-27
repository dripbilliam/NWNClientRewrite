using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // CX snapshots consume objects, parts, scenes and cameras. Lights have
    // their own list. Finish it after EndFrame (20), never on a texture wait.
    // A second write to an outstanding slot otherwise leaves DirtyMark
    // unchanged and DbLights can reuse the previous palette indefinitely.
    internal static void RegisterLightConsumption(FrameRegistry frames)
    {
        if (!frames.Register(FramePhase.PostPresent, 21, FinishLightRead, "NWNAnalog.finishLightRead"))
            throw new InvalidOperationException("CX refused light change consumption.");
    }

    private static void FinishLightRead()
    {
        var lights = SceneDb.Lights;
        if (lights.DirtyCount != 0) lights.TakeDirty();
    }

    [UnmanagedCallersOnly]
    public static int SetTileLights(int generation, int index, double r1, double g1, double b1,
                                    double r2, double g2, double b2)
    {
        try
        {
            RequireOwner();
            var area = _area ?? throw new InvalidOperationException("No active Alloy area for tile lights.");
            area.SetTileLights(generation, index, new((float)r1, (float)g1, (float)b1),
                               new((float)r2, (float)g2, (float)b2));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private static void CheckTilePalette(int index, Vector3 first, Vector3 second)
    {
        if (!float.IsFinite(first.LengthSquared()) || !float.IsFinite(second.LengthSquared()))
            throw new InvalidDataException($"Invalid palette for tile {index}.");
    }

    internal void SetTileLights(int generation, int index, Vector3 first, Vector3 second)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (generation != Generation || !SceneDb.Scenes.Valid(Scene))
            throw new InvalidOperationException($"Tile lights target an inactive area {generation}.");
        if ((uint)index >= (uint)_cells) throw new ArgumentOutOfRangeException(nameof(index));
        CheckTilePalette(index, first, second);
        // A palette can arrive while other cells are still loading. Only the
        // actual placement in this scene can receive it. CX ignores misses.
        int tile = TileBuild.At(Scene, index % _width, index / _width);
        if (tile < 0) throw new InvalidDataException($"Tile lights target unplaced cell {index}.");
        TileBuild.SetTileLights(Scene, SceneDb.TilePos[tile], first, second);
        _directorTiles[index] = _directorTiles[index] with { First = first, Second = second };
    }
}
