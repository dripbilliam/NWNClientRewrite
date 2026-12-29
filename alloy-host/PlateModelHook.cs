using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Services.Nameplate;

namespace NWNAnalog.AlloyHost;

internal static class PlateModelHook
{
    internal static Vector3? Rest(ModelDef model, int kind)
    {
        string hook = kind == NameplateNative.TypeCreature ? "HeadConjure" :
            (model.Name.Length > 4 ? model.Name[4..] : "") + "_head_hit";
        int node = model.Find(hook);
        if (node < 0) return null;
        Vector3 point = DbAnim.ModelRestPosition(model, node);
        if (!float.IsFinite(point.LengthSquared()))
            throw new InvalidDataException($"Invalid {hook} rest position on {model.Name}.");
        return point;
    }
}
