using System.Numerics;
using System.Reflection;
using CX.Alloy;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int Light(int generation, long id, int attached, double x, double y, double z,
                            double r, double g, double b)
    {
        try
        {
            if (attached is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(attached));
            CurrentArea(generation, id).Light((uint)id, attached != 0, new((float)x, (float)y, (float)z),
                new((float)r, (float)g, (float)b));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Unlight(int generation, long id)
    {
        try { CurrentArea(generation, id).Unlight((uint)id); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private readonly Dictionary<uint, DbId> _lamps = new();
    internal int Lamps => _lamps.Count;

    // Live-check observation only. Use the same CX lookup as SceneFeed.LightingAt
    // for both part and Lit identities. Never walk or re-evaluate light inputs.
    private static class LightCheck
    {
        internal static readonly Func<nint, DbId> Owner = typeof(SceneFeed)
            .GetMethod("LightOwner", BindingFlags.Static | BindingFlags.NonPublic, [typeof(nint)])
            ?.CreateDelegate<Func<nint, DbId>>() ?? throw new MissingMethodException(nameof(SceneFeed), "LightOwner");
    }

    internal object LocalLightOwners()
    {
        var placed = new HashSet<DbId>();
        var player = new List<object>();
        int invalid = 0;
        for (int i = 0; i < FrameInputs.LocalLightCount; ++i)
        {
            var owner = LightCheck.Owner(FrameInputs.LocalLightId[i]);
            if (FrameInputs.LightScene != Scene.Value || !SceneDb.Objects.Valid(owner) ||
                SceneDb.ObjScene[owner.Index] != Scene) { ++invalid; continue; }
            if (_lamps.ContainsValue(owner))
            {
                if (!placed.Add(owner)) ++invalid;
            }
            else if (_actors.TryGetValue(ControlledId, out var actor) &&
                     _viewLights.Values.FirstOrDefault(light => light.Object == owner) is var view &&
                     view.Object == owner && view.Parent == actor.Root)
                player.Add(new { program = view.Program, model = SceneDb.ObjModel[owner.Index]?.Name });
            else ++invalid;
        }
        return new { placed = placed.Count, player, invalid };
    }

    // Live placeable lights use the game's own separate FX model. Its light
    // node owns range, shadow request, priority and intensity. Only the colour
    // and offset come from the appearance and lightcolor table rows.
    internal unsafe void Light(uint id, bool attached, Vector3 position, Vector3 colour)
    {
        if (!float.IsFinite(position.LengthSquared()) || !float.IsFinite(colour.LengthSquared()))
            throw new InvalidDataException($"Invalid light for {id}.");
        DbId parent = default;
        if (attached && (!_props.TryGetValue(id, out parent) || !SceneDb.Objects.Valid(parent) || _unposed.Contains(parent)))
            throw new InvalidOperationException($"Missing root for light {id}.");

        if (_lamps.TryGetValue(id, out var obj))
        {
            if (!SceneDb.Objects.Valid(obj))
                throw new InvalidOperationException($"Stale Alloy light {id}.");
            ApplyLight(Scene, RequireSceneFacade(), obj, parent, position, colour);
            return;
        }

        obj = CreateLamp(LiveClient.NewAurObject, Scene, RequireSceneFacade(), parent, position, colour);
        try { _lamps.Add(id, obj); }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    internal void Unlight(uint id)
    {
        if (!_lamps.Remove(id, out var obj) || !SceneDb.Objects.Valid(obj))
            throw new InvalidDataException($"Missing Alloy light {id}.");
        DestroyModelObject(obj);
    }

    private void ClearLights()
    {
        foreach (uint id in _lamps.Keys.ToArray()) Unlight(id);
    }
}
