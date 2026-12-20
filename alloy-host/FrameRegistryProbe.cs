using System.Runtime.CompilerServices;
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
        bool refused = false;
        try { outer.EnableStandaloneCallbackGuard(); }
        catch (InvalidOperationException) { refused = true; }
        if (!refused) throw new InvalidOperationException("A sealed frame walk changed callback policy.");
        if (!inner.Sealed || !outer.Sealed ||
            outer.Register(FramePhase.PrePresent, 0, () => calls.Add("late"), "probe.late"))
            throw new InvalidOperationException("CX failed to seal the frame registry.");
        outer.Run(FramePhase.Start);
        outer.Run(FramePhase.PrePresent);
        outer.Run(FramePhase.PrePresent);
        if (!calls.SequenceEqual(["start", "inner", "tail", "inner", "tail"]))
            throw new InvalidOperationException("CX did not restore the outer frame walk.");

        CheckStandaloneFailures();
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    private static void ThrowFromCallback(Exception error) => throw error;

    private static void ExpectFailure(FrameRegistry registry, Exception expected)
    {
        try { registry.Run(FramePhase.PrePresent); }
        catch (Exception error) when (ReferenceEquals(error, expected))
        {
            if (error.StackTrace?.Contains(nameof(ThrowFromCallback), StringComparison.Ordinal) != true)
                throw new InvalidOperationException("Frame dispatch lost the throwing callback's stack.", error);
            return;
        }
        throw new InvalidOperationException("Frame dispatch swallowed the callback failure.");
    }

    private static void CheckStandaloneFailures()
    {
        var inner = new FrameRegistry();
        var outer = new FrameRegistry();
        var fault = new InvalidOperationException("Expected frame probe failure.");
        int attempts = 0, innerTail = 0, outerTail = 0;
        bool fail = true, catchInside = false;

        void Attempt()
        {
            attempts++;
            if (fail) ThrowFromCallback(fault);
        }

        void Nested()
        {
            if (catchInside) ExpectFailure(inner, fault);
            else inner.Run(FramePhase.PrePresent);
        }

        if (!inner.Register(FramePhase.PrePresent, 0, Attempt, "probe.throw") ||
            !inner.Register(FramePhase.PrePresent, 1, () => innerTail++, "probe.innerTail") ||
            !outer.Register(FramePhase.PrePresent, 0, Nested, "probe.nested") ||
            !outer.Register(FramePhase.PrePresent, 1, () => outerTail++, "probe.outerTail"))
            throw new InvalidOperationException("CX refused a frame probe callback.");
        inner.EnableStandaloneCallbackGuard();
        outer.EnableStandaloneCallbackGuard();
        inner.Seal();
        outer.Seal();

        ExpectFailure(inner, fault);
        if (attempts != 1 || innerTail != 0)
            throw new InvalidOperationException("CX ran a managed callback after a failed one.");

        ExpectFailure(outer, fault);
        if (attempts != 2 || innerTail != 0 || outerTail != 0)
            throw new InvalidOperationException("An unhandled inner failure did not stop both walks.");

        catchInside = true;
        outer.Run(FramePhase.PrePresent);
        if (attempts != 3 || innerTail != 0 || outerTail != 1)
            throw new InvalidOperationException("Handling an inner failure did not restore the outer walk.");

        catchInside = fail = false;
        outer.Run(FramePhase.PrePresent);
        if (attempts != 4 || innerTail != 1 || outerTail != 2)
            throw new InvalidOperationException("Frame callbacks did not recover on the next walk.");
    }
}
