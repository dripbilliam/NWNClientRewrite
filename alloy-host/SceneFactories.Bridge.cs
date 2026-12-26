using System.Reflection;
using System.Runtime.InteropServices;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

// SceneFns exposes these nonvirtual functions only to an executable hook.
// Bind the exact native entries once, without installing or replacing hooks.
internal static unsafe class SceneFactories
{
#if NWNANALOG_STANDALONE
    internal static readonly delegate* unmanaged<byte*, nint> Scene = Factory("OnNewCAurScene");
    internal static readonly delegate* unmanaged<byte*, nint> Camera = Factory("OnNewCAurCamera");

    private static delegate* unmanaged<byte*, nint> Factory(string name) =>
        (delegate* unmanaged<byte*, nint>)Bind(name, typeof(nint), [typeof(byte*)]);
#else
    internal static readonly delegate* unmanaged<byte*, nint> Scene = &SceneFns.OnNewCAurScene;
    internal static readonly delegate* unmanaged<byte*, nint> Camera = &SceneFns.OnNewCAurCamera;
#endif

    internal static nint Bind(string name, Type result, Type[] parameters)
    {
        var method = typeof(SceneFns).GetMethod(name, BindingFlags.NonPublic | BindingFlags.Static, parameters);
        if (method == null || method.ReturnType != result ||
            !method.IsDefined(typeof(UnmanagedCallersOnlyAttribute), false))
            throw new MissingMethodException(typeof(SceneFns).FullName, name);
        return method.MethodHandle.GetFunctionPointer();
    }
}
