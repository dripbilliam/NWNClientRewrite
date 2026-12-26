#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace CX.Framework;

// These native CX diagnostics are still exported in 0.18.6. The managed
// extender no longer imports them, but the standalone session needs to
// check ownership before installing callbacks and before freeing a scene.
public static unsafe partial class RustHost
{
    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_anim_scene_ray_armed();

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern nint cxrs_anim_scene_ray_world_scene();

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_anim_pose_armed();

    internal static bool AnimSceneRayArmed() => cxrs_anim_scene_ray_armed() != 0;
    internal static nint AnimSceneRayWorldScene() => cxrs_anim_scene_ray_world_scene();
    internal static bool AnimPoseArmed() => cxrs_anim_pose_armed() != 0;
}
#endif
