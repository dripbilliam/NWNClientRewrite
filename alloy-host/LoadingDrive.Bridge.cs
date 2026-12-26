#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Alloy;

// The event queue is independent of held movement. Borrow the current
// controller's six native slots and its walk-forward flag for one presentation.
internal sealed class LoadingDrive : IDisposable
{
    private static readonly LoadingDrive Frame = new();
    private readonly int[] _keys = new int[6];
    private LoadingDrive() { }

    internal static LoadingDrive? Current { get; private set; }
    internal ReadOnlySpan<int> DriveKeys => _keys;
    internal int DriveWalk { get; private set; }

    // The cover is processed by RequestWorld, before ScreenOwner.Present.
    internal static void RunPrePresent(ReadOnlySpan<int> keys, int walk)
    {
        using var input = Borrow(keys, walk);
        FrameRegistry.Global.Run(FramePhase.PrePresent);
    }

    internal static LoadingDrive? Borrow(ReadOnlySpan<int> keys, int walk)
    {
        if (Current != null) throw new InvalidOperationException("Nested loading drive input.");
        if (keys.IsEmpty && walk == 0) return null;
        if (keys.Length != Frame._keys.Length || (uint)walk > 1)
            throw new InvalidDataException("Invalid loading drive input.");
        foreach (int key in keys)
            if ((uint)key > 1) throw new InvalidDataException("Invalid loading drive slot.");
        keys.CopyTo(Frame._keys);
        Frame.DriveWalk = walk;
        return Current = Frame;
    }

    public void Dispose()
    {
        Current = null;
        Array.Clear(_keys);
        DriveWalk = 0;
    }
}
#endif
