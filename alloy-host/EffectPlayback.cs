using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static void ValidatePlayback(DbId obj, float speed, int flags, float start)
    {
        if (!SceneDb.Objects.Valid(obj) || !float.IsFinite(speed) || !float.IsFinite(start) ||
            (flags & ~(RunFlags.FadeOut | RunFlags.NoFadeIn | RunFlags.Loop | RunFlags.AddIn | RunFlags.InheritTime |
                       RunFlags.Queued | RunFlags.NoReuse | RunFlags.EndOnly | RunFlags.Trace | RunFlags.FadeNow)) != 0)
            throw new InvalidDataException("Invalid Alloy model playback.");
    }

    // Both the live effect and its preview must enter through Gob. CX reads
    // the animation-speed channel from the right shell before starting a run.
    internal static bool RequestEffectAnimation(DbId obj, string clip, float speed, int flags, float start) =>
        RequestEffectAnimation(obj, Encoding.UTF8.GetBytes(clip + "\0"), speed, flags, start);

    private static unsafe bool RequestEffectAnimation(DbId obj, ReadOnlySpan<byte> clip, float speed, int flags, float start)
    {
        if (clip.IsEmpty || clip[^1] != 0) throw new InvalidDataException("Expected a terminated animation name.");
        fixed (byte* text = clip)
            return RequestEffectAnimation(obj, text, speed, flags, start);
    }

    internal static unsafe bool RequestEffectAnimation(DbId obj, byte* clip, float speed, int flags, float start)
    {
        ValidatePlayback(obj, speed, flags, start);
        nint shell = Facade.ObjectShell(obj);
        if (shell == 0 || Facade.ObjectId(shell) != obj || clip == null)
            throw new InvalidDataException("Invalid CX effect animation owner or name.");
        return new Gob(shell).PlayAnimation((nint)clip, speed, flags, start) != 0;
    }
}