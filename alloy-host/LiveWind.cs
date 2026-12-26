using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
    internal static void BindWind(ExtenderLog log, DbId scene)
    {
        if (_seconds == null) throw new InvalidOperationException("Missing standalone scene clock.");
        fixed (float* delta = _seconds) AlloyWind.AttachStandalone(log, scene, delta);
        if (!AlloyWind.Owned) throw new InvalidOperationException("CX wind disabled in the standalone scene.");
    }
}

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int ActorWind(int generation, long id, int enabled)
    {
        try
        {
            CurrentArea(generation, id).SetActorWind((uint)id, Flag(enabled));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int AreaWind(int generation, double x, double y, double z, double yaw, double pitch)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            AlloyWind.TuneStandalone(area.Scene, new((float)x, (float)y, (float)z), (float)yaw, (float)pitch);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void SetActorWind(uint id, bool enabled)
    {
        if (!AlloyWind.Owned || Scene != AlloyWind.StandaloneScene ||
            !_actors.TryGetValue(id, out var actor) || actor.IsItem || !actor.Posed ||
            !SceneDb.Objects.Valid(actor.Root) || SceneDb.ObjScene[actor.Root.Index] != Scene)
            throw new InvalidOperationException($"No current CX creature wind owner for {id}.");
        SetCreatureWind(actor.Root, enabled);
    }
}
