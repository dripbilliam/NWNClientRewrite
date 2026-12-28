using System.Numerics;
using CX.Alloy.Mdl;

namespace CX.Alloy.Db;

// Authored model coordinates, independent of a live part's pose and placement.
public static unsafe partial class DbAnim
{
    internal static Vector3 ModelRestPosition(ModelDef model, int node) =>
        RestWorld(model, node).Translation;
}
