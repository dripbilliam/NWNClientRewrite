using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal static class WorldPick
{
    internal static HitQuery Create(DbId scene, Vector3 from, Vector3 to, ulong? pickMask)
    {
        HitQuery query;
        if (pickMask is ulong mask)
        {
            query = HitQuery.Pick(scene, from, to);
            query.SurfaceMask = mask;
            query.BoxExpand = SeamHit.BoxMargin;
        }
        else query = HitQuery.Ray(scene, from, to, statics: true);
        query.Ground = false;
        return query;
    }

    internal static void BindOwners(ref HitQuery query, ulong[] ignored, ReadOnlySpan<uint> eligible)
    {
        query.IgnoreBits = ignored;
        if ((query.SurfaceMask & (1UL << HitQuery.TriggerSurface)) != 0)
            query.StandaloneTriggerIds = eligible.ToArray();
    }
}
