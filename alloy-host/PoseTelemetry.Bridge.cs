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

    // Diagnostics only. Use one as the divisor to collect exact event totals
    // from CX's period report. No gameplay or rendering decisions read this.
    internal static (int Steps, int Rays, int Tiles, int Placeables, int Strided, int Followed) TakePoseCheck()
    {
        var report = AnimPoseStats(1, 0, 0);
        var match = System.Text.RegularExpressions.Regex.Match(report,
            @" ([0-9]+)\.0 gobs/f, ([0-9]+)\.0 rays/f, hits ([0-9]+)\.0 tile \+ ([0-9]+)\.0 placeable/f, .*? ([0-9]+)\.0 strided, .*? ([0-9]+)\.0 attachments posed/f,");
        if (!match.Success) throw new InvalidDataException("Cannot read native CX pose counters.");
        int Read(int i) => int.Parse(match.Groups[i].Value, System.Globalization.CultureInfo.InvariantCulture);
        return (Read(1), Read(2), Read(3), Read(4), Read(5), Read(6));
    }
}
#endif
