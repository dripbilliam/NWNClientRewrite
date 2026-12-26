using System.Numerics;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

internal static unsafe class SceneAmbientInput
{
    // SetAmbient is nonvirtual. CX installs this entry only on the original
    // executable. Bind its native ABI once, without changing CX's hook table.
    private static readonly CAurSceneSetAmbientFn SetAmbient = (CAurSceneSetAmbientFn)
        SceneFactories.Bind("OnSetAmbient", typeof(void), [typeof(nint), typeof(VectorArg)]);

    internal static void Set(nint world, Vector3 colour)
    {
        var rgb = new Vec3 { X = colour.X, Y = colour.Y, Z = colour.Z };
        SetAmbient(world, VectorArg.Of(&rgb));
    }
}
