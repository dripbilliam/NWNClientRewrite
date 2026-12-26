using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

// Sample an authored CX control animation without changing its visibility.
internal static class ControlAnimation
{
    internal static void Sample(DbId obj, string clip, float sample)
    {
        DbAnim.GetAnimation(obj, clip, out float time, out float duration);
        if (duration < 0) throw new InvalidDataException($"Missing control animation {clip}.");
        if (DbAnim.CurrentAnimation(obj) == clip && time == sample) return;
        if (DbAnim.PlayAnimation(obj, clip, 0, RunFlags.NoFadeIn | RunFlags.NoReuse, sample) == 0)
            throw new InvalidDataException($"CX rejected control animation {clip}.");
        DbAnim.AnimateObject(obj, 0);
    }
}
