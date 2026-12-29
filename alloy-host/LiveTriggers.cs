using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using Vec3 = CX.Engine.Vec3;
using CX.Services.Camera;
using CX.Services.Interact;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Transition rows can arrive before the first terrain cell. The CX
    // scene identity is valid as soon as the area's camera is attached.
    private static DbId TriggerScene(int generation, long id)
    {
        if (id <= 0 || id > uint.MaxValue)
            throw new InvalidDataException("Invalid transition object ID.");
        return CameraArea(generation).Scene;
    }

    [UnmanagedCallersOnly]
    public static int TriggerCreate(int generation, long id, Vector3* vertices, int vertexCount,
                                    int* indices, int indexCount)
    {
        try
        {
            var scene = TriggerScene(generation, id);
            if (vertices == null || indices == null || vertexCount is < 3 or > 255 ||
                indexCount < 3 || indexCount > 3 * (vertexCount - 2))
                throw new InvalidDataException($"Invalid transition polygon {id}.");
            var outline = new ReadOnlySpan<Vector3>(vertices, vertexCount);
            foreach (var p in outline)
                if (!float.IsFinite(p.X) || !float.IsFinite(p.Y) || !float.IsFinite(p.Z))
                    throw new InvalidDataException($"Invalid transition vertex for {id}.");
            if (!DbTriggers.AddStandalone(scene, (uint)id, outline, new ReadOnlySpan<int>(indices, indexCount)))
                throw new InvalidDataException($"CX refused transition {id} in area {generation}.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int TriggerHighlight(int generation, long id, int on, double height, int half)
    {
        try
        {
            var scene = TriggerScene(generation, id);
            if ((uint)(on | half) > 1 || !float.IsFinite((float)height))
                throw new InvalidDataException($"Invalid transition settings for {id}.");
            if (!DbTriggers.SetStandaloneHighlight(scene, (uint)id, (byte)on, (float)height, (byte)half))
                throw new InvalidDataException($"Missing transition {id} in area {generation}.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int TriggerParams(int generation, long id, double red, double green, double blue, double alpha)
    {
        try
        {
            var scene = TriggerScene(generation, id);
            var rgb = new Vector3((float)red, (float)green, (float)blue);
            if (!float.IsFinite(rgb.X) || !float.IsFinite(rgb.Y) || !float.IsFinite(rgb.Z) ||
                !float.IsFinite((float)alpha))
                throw new InvalidDataException($"Invalid transition colour for {id}.");
            if (!DbTriggers.SetStandaloneParams(scene, (uint)id, rgb, (float)alpha))
                throw new InvalidDataException($"Missing transition {id} in area {generation}.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Gameplay range and labels read the prism CX owns. No second shape
    // is built from the receipt, and no bound survives scene retirement.
    [UnmanagedCallersOnly]
    public static int TriggerBounds(int generation, long id, Vector3* bounds)
    {
        try
        {
            if (bounds == null) throw new ArgumentNullException(nameof(bounds));
            var entry = CurrentTrigger(generation, id);
            bounds[0] = entry.Min;
            bounds[1] = entry.Max;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static DbTriggers.Entry CurrentTrigger(int generation, long id)
    {
        var scene = TriggerScene(generation, id);
        for (int i = 0; i < DbTriggers.Count; ++i)
        {
            var entry = DbTriggers.At(i);
            if (entry.Scene == scene && entry.Payload == id) return entry;
        }
        throw new InvalidDataException($"Missing transition {id} in area {generation}.");
    }

    // Pointer selection already identified the exit. Give CX the same
    // unraised network outline and player position as a transition key.
    [UnmanagedCallersOnly]
    public static int TriggerWalkPoint(int generation, uint id, uint playerId, Vector3* player,
        Vector3* position, Vector3* vertices, int count, int transition, int trap, Vector3* result)
    {
        try
        {
            _ = CurrentTrigger(generation, id);
            if (player == null || position == null || result == null || vertices == null || count is < 3 or > 255 ||
                !float.IsFinite(player->LengthSquared()) || !float.IsFinite(position->LengthSquared()))
                throw new InvalidDataException($"Invalid CX transition input for {id}.");
            foreach (var p in new ReadOnlySpan<Vector3>(vertices, count))
                if (!float.IsFinite(p.LengthSquared()))
                    throw new InvalidDataException($"Invalid CX transition outline for {id}.");
            var fields = new InteractFields
            {
                Type = TabTargetCore.TypeTrigger, Position = *position, Vertices = (Vec3*)vertices,
                VertexCount = count, AreaTransition = transition, IsTrap = trap
            };
            if (InteractEngineWorld.Read(id, playerId, fields) is not { Kind: ThingKind.Transition } exit)
                throw new InvalidDataException($"CX rejected transition {id}.");
            var point = InteractCore.WalkPoint(exit, *player);
            if (!float.IsFinite(point.LengthSquared())) throw new InvalidDataException($"Invalid CX walk point for {id}.");
            *result = point;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int TriggerRemove(int generation, long id)
    {
        try
        {
            if (!DbTriggers.RemoveStandalone(TriggerScene(generation, id), (uint)id))
                throw new InvalidDataException($"Missing transition {id} in area {generation}.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
