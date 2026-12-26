using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class WindSessionCheck
{
    private static readonly Vector3 Start = new(2, 2, -.34f);
    private static readonly Vector3 Moved = new(2.25f, 2, -.34f);

    private static int Sources(out Vector3 at, out float radius, out float duration, out float strength, out float left)
    {
        Span<Vector3> positions = stackalloc Vector3[2];
        Span<float> r = stackalloc float[2], d = stackalloc float[2], s = stackalloc float[2], l = stackalloc float[2];
        int count = AlloyWind.PointSources(positions, r, d, s, l);
        at = positions[0]; radius = r[0]; duration = d[0]; strength = s[0]; left = l[0];
        return count;
    }

    private static int Count => Sources(out _, out _, out _, out _, out _);

    // A live installed creature must reach CX's movement check even in the
    // control. An uninitialized Gob would also produce zero point sources.
    internal static void Original(ExtenderLog log, HookService hooks, DbId obj, nint world)
    {
        if (!ViewKnobs.Wind.V || AlloyWind.Owned || Count != 0)
            throw new InvalidDataException("Expected wind enabled and no prior wind owner.");
        AlloyWind.Attach(log);
        AlloyWind.Install(log, hooks);
        LiveArea.SetCreatureWind(obj, true);
        try
        {
            Step(Start);
            Step(Moved);
            if ((SceneDb.ObjSeamFlags[obj.Index] & (uint)SeamFlag.Wind) == 0 ||
                SceneDb.ObjSeamWind[obj.Index] != 2.5f || AlloyWind.Owned || Count != 0)
                throw new InvalidDataException("Recheck upstream wind access for a moved creature.");
            Console.WriteLine($"CX wind original moved=True strength=2.5 owned={AlloyWind.Owned} sources={Count} {AlloyWind.Describe()}");
            Step(Start);
        }
        finally { LiveArea.SetCreatureWind(obj, false); }

        void Step(Vector3 pos)
        {
            LiveArea.PoseRoot(obj, pos, Quaternion.Identity);
            AlloyWind.Tick(0, .016f);
            ((delegate* unmanaged<nint, float, void>)SceneSlots.Table[5])(world, .016f);
            if (SceneDb.ObjSeamPrevPos[obj.Index] != pos)
                throw new InvalidDataException("The CX creature did not reach MovedGust.");
        }
    }
}
