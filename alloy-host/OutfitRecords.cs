using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static (int seated, int submitted, int stale, int inView) OutfitRecords(
        IEnumerable<DbId> pieces, DbId camera, bool grafts = true)
    {
        // CX can route every dynamic slot to GPU culling. Test its published
        // world boxes separately from admission to the draw list.
        if (!DbCamera.BuildView(camera, 0, 0, 640, 360, 640, 360, default, out var view) ||
            !view.Valid || !view.Perspective) throw new InvalidDataException("No equipment check view.");
        Span<CullPlane> planes = stackalloc CullPlane[6];
        CullPass.Planes(view.View * view.Proj, planes, DbCamera.PosOf(camera));
        int inView = 0;
        int seated = 0, submitted = 0, stale = 0;
        foreach (DbId piece in pieces)
        {
            int o = piece.Index;
            if (DbAnim.Grafted(o) != grafts) continue;
            int first = SceneDb.ObjPartFirst[o];
            for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
            {
                int slot = SceneDb.PartSlot[p];
                if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                ++seated;
                if (AreaGrid.BoxInFrustum(planes, in AlloyRenderer._oBox[slot], 0f)) ++inView;
                ref var record = ref AlloyRenderer._dData[slot];
                if (!NearPose(record.Model, SceneDb.PartWorld[p])) ++stale;
                int draw = Array.IndexOf(AlloyRenderer._dSlot, slot, 0, AlloyRenderer._drawN);
                if (draw >= 0 && AlloyRenderer._dCount[draw] > 0 && record.Alpha > 0) ++submitted;
            }
        }
        return (seated, submitted, stale, inView);
    }

    private static bool NearPose(in Matrix4x4 a, in Matrix4x4 b) =>
        Vector3.Distance(a.Translation, b.Translation) < .0002f &&
        Vector3.Distance(Vector3.TransformNormal(Vector3.UnitX, a), Vector3.TransformNormal(Vector3.UnitX, b)) < .0002f &&
        Vector3.Distance(Vector3.TransformNormal(Vector3.UnitY, a), Vector3.TransformNormal(Vector3.UnitY, b)) < .0002f &&
        Vector3.Distance(Vector3.TransformNormal(Vector3.UnitZ, a), Vector3.TransformNormal(Vector3.UnitZ, b)) < .0002f;
}
