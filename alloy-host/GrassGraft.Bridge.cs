#if NWNANALOG_STANDALONE
using CX.Alloy.Db;

namespace CX.Alloy;

internal static unsafe partial class GrassField
{
    // A modular body carries its geometry on Gob.Append pieces. Held equipment
    // and reference models do not supply body geometry for an empty skeleton.
    private static bool HasStandaloneBody(DbId scene, int index)
    {
        if (!StandaloneWorldInPass || scene != AlloyRenderer.DbPassScene) return false;
        DbId root = SceneDb.Objects.IdAt(index);
        foreach (DbId piece in SceneDb.Pieces(root))
        {
            int o = piece.Index;
            if (SceneDb.ObjScene[o] == scene && SceneDb.ObjAttachTo[o] == root &&
                SceneDb.ObjVisible[o] && DbAnim.Grafted(o) &&
                SceneDb.HitObjBMin[o].X <= SceneDb.HitObjBMax[o].X) return true;
        }
        return false;
    }
}
#endif
