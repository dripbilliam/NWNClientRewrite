using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static int CheckCreatureReceivers(DbId wearer, IEnumerable<DbId> pieces, Action<bool, string> Require)
    {
        int receivers = 0;
        foreach (DbId piece in pieces)
        {
            int o = piece.Index;
            var gob = new CX.Engine.Gob(Facade.ObjectShell(piece));
            bool kind = gob.ExternalType == CX.Framework.EngineLayout.GobKindCreature;
            bool flagged = (SceneDb.ObjFlags[o] & ObjFlag.Creature) != 0;
            Require(ObjectSlots.Has(piece, SeamFlag.Character) == (piece == wearer),
                $"CX character designation on {SceneDb.ObjModel[o]?.Name} disagrees with wearer");
            Require(kind == (piece == wearer) && flagged == kind,
                $"CX creature kind on {SceneDb.ObjModel[o]?.Name}: external={kind}, flag={flagged}");
            int first = SceneDb.ObjPartFirst[o];
            for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
            {
                int slot = SceneDb.PartSlot[p];
                if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                Require(AlloyRenderer.SlotCreatureObj(slot) == (wearer.IsNull ? -1 : wearer.Index),
                    $"split CX creature receiver on {SceneDb.ObjModel[o]?.Name}");
#if NWNANALOG_STANDALONE
                AlloyRenderer.ClassifySlotCharacter(slot, out bool character, out bool player);
                Require(character == (!wearer.IsNull || player),
                    $"CX character LOD on {SceneDb.ObjModel[o]?.Name} disagrees with its owner");
#endif
                ++receivers;
            }
        }
        Require(receivers > 0, "missing equipment receivers");
        return receivers;
    }

    private static (int grafts, int riders) CheckAttachmentLists(DbId wearer, IEnumerable<DbId> pieces, Action<bool, string> Require)
    {
        // An appended body model belongs to the composition, never
        // the 16-entry list of independent riders (cloak, weapons, etc.).
        int grafts = 0, riders = 0;
        foreach (DbId piece in pieces)
        {
            if (piece == wearer) continue;
            int o = piece.Index;
            DbId owner = SceneDb.ObjAttachTo[o];
            var list = new CX.Engine.Gob(Facade.ObjectShell(owner)).AttachArray;
            nint shell = Facade.ObjectShell(piece);
            int matches = 0;
            for (int k = 0; k < list.Count; ++k)
                if (list[k] == shell) ++matches;
            if (DbAnim.Grafted(o))
            {
                Require(matches == 0 && SceneDb.ObjSeamAppendOwner[o] == wearer,
                    $"graft consumed a rider slot: {SceneDb.ObjModel[o]?.Name}");
                ++grafts;
            }
            else
            {
                Require(matches == 1 && SceneDb.ObjSeamAppendOwner[o].IsNull,
                    $"missing or duplicate rider: {SceneDb.ObjModel[o]?.Name}");
                ++riders;
            }
        }
        Require(grafts > 0 && riders > 0, "missing body pieces or equipment");
        return (grafts, riders);
    }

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
