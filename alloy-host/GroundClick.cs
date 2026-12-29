using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class GroundClick
{
    // Only walkable tile faces can answer a ground click. Supply the active
    // area's Walk column and let CX select and intersect the geometry.
    internal static bool Cast(DbId scene, Vector3 from, Vector3 to, long surfaceMask,
                              out HitResult hit, ExtenderLog? log = null)
    {
#if NWNANALOG_STANDALONE
        var query = HitQuery.Ray(scene, from, to, statics: false);
        query.Ground = false;
#else
        var query = HitQuery.Ray(scene, from, to, statics: false, ground: false);
#endif
        query.Objects = false;
        query.SurfaceMask = unchecked((ulong)surfaceMask) & HitQuery.NoTriggers;
#if NWNANALOG_STANDALONE
        HitFeed.Sync(scene, query.Objects);
#else
        HitFeed.Sync();
#endif
        bool found = HitTest.Cast(in query, out hit);
        if (log != null && HitTest.Casts <= 4)
            log.Info($"CX ground mask={query.SurfaceMask:x} world={SceneDb.SceneIsWorld[scene.Index]} cells={HitTest.CellVisits} objects={HitTest.ObjTests} parts={HitTest.PartTests} faces={HitTest.FaceTests} {HitFeed.Stats()}");
        if (!found) return false;
        if (hit.Kind != HitKind.Static || hit.Part < 0 || hit.Face < 0 ||
            !SceneDb.Objects.Valid(hit.Obj) || SceneDb.ObjScene[hit.Obj.Index] != scene ||
            !float.IsFinite(hit.Point.LengthSquared()))
            throw new InvalidOperationException("Unexpected CX walkmesh result.");
        return true;
    }
}
