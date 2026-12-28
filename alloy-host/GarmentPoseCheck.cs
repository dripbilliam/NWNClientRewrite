using System.Numerics;
using CX.Alloy.Db;
using CX.Services.Anim;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // CX applies the wearer's corrected local rotations after both clip
    // evaluations. This also checks a fade when raw run weights can differ.
    private static int CheckGarmentPose(DbId root, DbId robe, int frame)
    {
        PoseService.Bones body = default, cloth = default;
        PoseRig.FindBones(root, RigMap.Stock, ref body);
        PoseRig.FindBones(robe, RigMap.Stock, ref cloth);
        int matched = 0;
        for (int k = 0; k < PoseService.Bones.Count; ++k)
        {
            if (body[k] == 0 || cloth[k] == 0) continue;
            Quaternion a = SceneDb.PartRot[PoseRig.Index(body[k])];
            Quaternion b = SceneDb.PartRot[PoseRig.Index(cloth[k])];
            float error = Math.Abs(1f - Math.Abs(Quaternion.Dot(Quaternion.Normalize(a), Quaternion.Normalize(b))));
            if (!(error < .000002f))
                throw new InvalidDataException($"Robe differs from wearer at frame {frame}, joint {k}, rotation error {error}.");
            ++matched;
        }
        if (matched != 10) throw new InvalidDataException($"Expected 10 matching joints, found {matched} in the equipped robe.");
        return matched;
    }
}
