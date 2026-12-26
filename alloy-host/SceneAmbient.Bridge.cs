using System.Numerics;
using System.Reflection;
using System.Runtime.InteropServices;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

internal static unsafe class SceneAmbientInput
{
    // SetAmbient is nonvirtual. CX installs this entry only on the original
    // executable. Bind its native ABI once, without changing CX's hook table.
    private static readonly CAurSceneSetAmbientFn SetAmbient = Bind();

    private static CAurSceneSetAmbientFn Bind()
    {
        var method = typeof(SceneFns).GetMethod("OnSetAmbient", BindingFlags.NonPublic | BindingFlags.Static,
            [typeof(nint), typeof(VectorArg)]);
        if (method == null || method.ReturnType != typeof(void) ||
            !method.IsDefined(typeof(UnmanagedCallersOnlyAttribute), false))
            throw new MissingMethodException(typeof(SceneFns).FullName, "OnSetAmbient");
        return (CAurSceneSetAmbientFn)method.MethodHandle.GetFunctionPointer();
    }

    internal static void Set(nint world, Vector3 colour)
    {
        var rgb = new Vec3 { X = colour.X, Y = colour.Y, Z = colour.Z };
        SetAmbient(world, VectorArg.Of(&rgb));
    }
}
