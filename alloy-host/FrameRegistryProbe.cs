using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class FrameRegistryProbe
{
    internal static void Check()
    {
        // CX dispatches managed callbacks from Rust. Verify a rejected
        // registration and nested walks without throwing across that ABI.
        var inner = new FrameRegistry();
        var outer = new FrameRegistry();
        var calls = new List<string>();
        if (!inner.Register(FramePhase.PrePresent, 0, () => calls.Add("inner"), "probe.inner") ||
            !outer.Register(FramePhase.PrePresent, 1, () => calls.Add("tail"), "probe.tail") ||
            !outer.Register(FramePhase.PrePresent, 0, () => inner.Run(FramePhase.PrePresent), "probe.nested") ||
            !outer.Register(FramePhase.Start, 0, () => calls.Add("start"), "probe.start"))
            throw new InvalidOperationException("CX refused a frame probe callback.");
        inner.Seal();
        outer.Seal();
        if (!inner.Sealed || !outer.Sealed ||
            outer.Register(FramePhase.PrePresent, 0, () => calls.Add("late"), "probe.late"))
            throw new InvalidOperationException("CX failed to seal the frame registry.");
        outer.Run(FramePhase.Start);
        outer.Run(FramePhase.PrePresent);
        outer.Run(FramePhase.PrePresent);
        if (!calls.SequenceEqual(["start", "inner", "tail", "inner", "tail"]))
            throw new InvalidOperationException("CX did not restore the outer frame walk.");
    }
}
