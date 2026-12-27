using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static bool Flag(int value) => value switch
    {
        0 => false,
        1 => true,
        _ => throw new ArgumentOutOfRangeException(nameof(value))
    };

    [UnmanagedCallersOnly]
    public static int Actor(int generation, long id)
    {
        try { CurrentArea(generation, id).Actor((uint)id, admitting: true); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Item(int generation, long id)
    {
        try { CurrentArea(generation, id).Item((uint)id); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PieceOnModel(int generation, long id, byte* model, byte* anchor, double scale, int follow,
                                   byte* bitmap, int isPlt, byte* envmap, int parentIndex, int graft)
    {
        try
        {
            CurrentArea(generation, id).Piece((uint)id, Text(model), Text(anchor), (float)scale, Flag(follow),
                Text(bitmap), Flag(isPlt), Text(envmap), parentIndex, Flag(graft));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ItemPalette(int generation, long id, byte* bitmap)
    {
        try
        {
            CurrentArea(generation, id).ItemPalette((uint)id, Text(bitmap));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int DyeRows(int generation, long id, int* rows, int count)
    {
        try
        {
            if (rows == null || count != CX.Alloy.Db.PltColors.Layers)
                throw new InvalidDataException("Expected ten absolute PLT rows.");
            CurrentArea(generation, id).Dye((uint)id, new ReadOnlySpan<int>(rows, count));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ActorPose(int generation, long id, double x, double y, double z, double yaw,
                                double visualScale, double opacity)
    {
        try
        {
            CurrentArea(generation, id).ActorPose((uint)id, new Vector3((float)x, (float)y, (float)z), (float)yaw,
                (float)visualScale, (float)opacity);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int GetAnimation(int generation, long id, int index, byte* name, float* times)
    {
        try
        {
            if (times == null) throw new ArgumentNullException(nameof(times));
            var owner = CurrentArea(generation, id).AnimationOwner((uint)id, index);
            // Slot 8 reports a length even when there is no queued run. The
            // opaque Animation* has no meaning outside the CX object lifetime.
            DbAnim.GetAnimation(owner, Text(name), out float time, out float length);
            times[0] = time;
            times[1] = length;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int LoadAddInAnimations(int generation, long id, int index, byte* resref)
    {
        try
        {
            CurrentArea(generation, id).LoadAddInAnimations((uint)id, index, Text(resref));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int RemoveAddInAnimations(int generation, long id, int index)
    {
        try
        {
            var owner = CurrentArea(generation, id).AnimationOwner((uint)id, index);
            DbAnim.RemoveAddInAnimations(owner);
            _area!.ForgetDirectorAddIn((uint)id, owner);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PlayAnimationWithAdmission(int generation, long id, int index, byte* clip, double speed, int flags, double start, int initialRun)
    {
        try
        {
            // A valid request on an optional member can return zero. Preserve
            // CX's result separately from a stale owner or invalid argument.
            return CurrentArea(generation, id).PlayAnimation((uint)id, index, Text(clip), (float)speed,
                flags, (float)start, Flag(initialRun)) ? 0 : 2;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int BeginLookAt(int generation, long id, long target, byte* targetPart, byte* ownPart,
                                  double yaw, double pitch, double range)
    {
        try
        {
            var area = CurrentArea(generation, id);
            area.BeginLookAt((uint)id, checked((uint)target), Text(targetPart), Text(ownPart),
                (float)yaw, (float)pitch, (float)range);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int EndLookAt(int generation, long id)
    {
        try { CurrentArea(generation, id).EndLookAt((uint)id); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int RemoveActor(int generation, long id)
    {
        try { CurrentArea(generation, id).RemoveActor((uint)id); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}
