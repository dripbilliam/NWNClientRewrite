using System.Numerics;
using System.Runtime.InteropServices;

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
        try { CurrentArea(generation, id).Actor((uint)id); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int Piece(int generation, long id, byte* model, byte* anchor, double scale, int follow,
                            byte* bitmap, int isPlt, byte* envmap)
    {
        try
        {
            CurrentArea(generation, id).Piece((uint)id, Text(model), Text(anchor), (float)scale, Flag(follow),
                Text(bitmap), Flag(isPlt), Text(envmap));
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
    public static int PlayAnimation(int generation, long id, int index, byte* clip, double speed, int flags, double start)
    {
        try { CurrentArea(generation, id).PlayAnimation((uint)id, index, Text(clip), (float)speed, flags, (float)start); return 0; }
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
