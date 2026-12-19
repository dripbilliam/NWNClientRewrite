using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // The caller supplies the current client-known and selectable object IDs.
    // An empty set still admits the area's walkmesh.
    [UnmanagedCallersOnly]
    public static int PickWorld(int generation, long surfaceMask, float* from, float* to,
        uint* eligible, int count, float* point, long* id) =>
        CastWorld(generation, from, to, eligible, count, point, id, unchecked((ulong)surfaceMask));

    [UnmanagedCallersOnly]
    public static int CastSight(int generation, float* from, float* to,
        uint* doors, int count, float* point, long* id) =>
        CastWorld(generation, from, to, doors, count, point, id, null);

    private static int CastWorld(int generation, float* from, float* to,
        uint* eligible, int count, float* point, long* id, ulong? pickMask)
    {
        try
        {
            var area = CameraArea(generation);
            if (from == null || to == null || point == null || id == null ||
                count < 0 || (count > 0 && eligible == null))
                throw new ArgumentException("Invalid world pick arguments.");
            Vector3 a = new(from[0], from[1], from[2]), b = new(to[0], to[1], to[2]);
            if (!float.IsFinite(Vector3.DistanceSquared(a, b)))
                throw new ArgumentException("Invalid world pick segment.");
            // Sight belongs to the admitted scene and has no screen coordinates.
            if (pickMask.HasValue && (_ui == 0 ? !area.HasSubmittedCamera : !area.CameraPresented || _window?.Aligned != true))
                return 3;
            if (a == b) return 2;
            HitQuery query;
            if (pickMask is ulong mask)
            {
                query = HitQuery.Pick(area.Scene, a, b);
                query.SurfaceMask = mask;
                query.BoxExpand = SeamHit.BoxMargin;
                query.Ground = false;
            }
            else query = HitQuery.Ray(area.Scene, a, b, statics: true, ground: false);
            if (!area.CastWorld(query, new ReadOnlySpan<uint>(eligible, count),
                    out HitResult hit, out long owner))
                return 2;
            hit.Point.CopyTo(new Span<float>(point, 3));
            *id = owner;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal bool CastWorld(HitQuery query, ReadOnlySpan<uint> eligible,
        out HitResult hit, out long owner)
    {
        // Input can arrive after admission and before SeamDraw. Settle is
        // CX's non-stepping boundary for post-Animate changes. It also
        // notices a new tenant in an already dirty object slot.
        DbAnim.Settle();
        // SeamHit accepts an exclusion bit for each CX object slot. Establish
        // these from the current disclosure only. Never retain an index across
        // a streaming change or give sky, FX or retired pieces a selection ID.
        var ignored = new ulong[(SceneDb.Objects.High + 63) >> 6];
        Array.Fill(ignored, ulong.MaxValue);
        var owners = new Dictionary<DbId, uint>();
        void Admit(DbId obj, uint id)
        {
            if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene) return;
            if (!owners.TryAdd(obj, id))
            {
                if (owners[obj] != id) throw new InvalidOperationException("Ambiguous world pick owner.");
                return;
            }
            ignored[obj.Index >> 6] &= ~(1UL << (obj.Index & 63));
            foreach (var child in SceneDb.Pieces(obj)) Admit(child, id);
        }
        foreach (uint id in eligible)
        {
            if (_actors.TryGetValue(id, out var body))
            {
                if (!body.Posed || body.AdmissionOpen) continue;
                foreach (DbId obj in body.Pieces) Admit(obj, id);
            }
            else if (_props.TryGetValue(id, out DbId prop)) Admit(prop, id);
        }
        query.IgnoreBits = ignored;
        if ((query.SurfaceMask & (1UL << HitQuery.TriggerSurface)) != 0)
            query.StandaloneTriggerIds = eligible.ToArray();
        owner = -1;
        if (!HitTest.Cast(in query, out hit)) return false;
        if (!float.IsFinite(hit.Point.LengthSquared()))
            throw new InvalidOperationException("CX returned a nonfinite world pick.");
        if (hit.Surface == HitQuery.TriggerSurface && hit.Trigger != 0)
        {
            if (hit.Trigger < 0 || hit.Trigger > uint.MaxValue || !eligible.Contains((uint)hit.Trigger))
                throw new InvalidOperationException("CX returned an undisclosed transition.");
            owner = hit.Trigger;
        }
        else if (hit.Kind == HitKind.Object)
        {
            if (!owners.TryGetValue(hit.Obj, out uint id))
                throw new InvalidOperationException("CX returned a stale world object.");
            owner = id;
        }
        else if (hit.Kind != HitKind.Static)
            throw new InvalidOperationException("Unexpected CX hit class.");
        return true;
    }
}
