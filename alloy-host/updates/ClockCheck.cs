using CX.Alloy;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class ClockCheck
{
    internal static void Run()
    {
        if (FrameDelta.Ready) throw new InvalidOperationException("Expected an unbound clock.");
        float other = float.NaN;
        try { FrameDelta.BindStandalone(&other); throw new InvalidDataException("Accepted NaN"); }
        catch (ArgumentException) { }
        try { FrameDelta.BindStandalone(null); throw new InvalidDataException("Accepted null"); }
        catch (ArgumentException) { }
        for (int session = 0; session < 2; session++)
        {
            WindowInputs.AttachClock();
            try
            {
                if (!FrameDelta.Ready || FrameDelta.Missing != null ||
                    FrameDelta.Delta(FrameDelta.DtFloor) != FrameDelta.DtFloor)
                    throw new InvalidDataException("New frame clock did not publish zero seconds.");
                other = 0.5f;
                try { FrameDelta.BindStandalone(&other); throw new InvalidDataException("Replaced active owner"); }
                catch (InvalidOperationException) { }
                try { FrameDelta.UnbindStandalone(&other); throw new InvalidDataException("Detached another owner"); }
                catch (InvalidOperationException) { }
                try { FrameDelta.UnbindStandalone(null); throw new InvalidDataException("Detached null owner"); }
                catch (InvalidOperationException) { }
                WindowInputs.PublishSeconds(0.125f);
                GC.Collect(2, GCCollectionMode.Forced, blocking: true, compacting: true);
                foreach (float invalid in new[] { -1f, float.NaN, float.PositiveInfinity })
                {
                    try { WindowInputs.PublishSeconds(invalid); throw new InvalidDataException("Invalid clock sample"); }
                    catch (ArgumentOutOfRangeException) { }
                }
                if (FrameDelta.Delta(FrameDelta.DtFloor) != 0.125f)
                    throw new InvalidDataException("Lost the accepted sample.");
                WindowInputs.PublishSeconds(0.25f);
                if (FrameDelta.Delta(FrameDelta.DtFloor) != 0.25f)
                    throw new InvalidDataException("Clock update was not observed.");
            }
            finally { WindowInputs.DetachClock(); }
            if (FrameDelta.Ready || FrameDelta.Missing != SymbolMap.DeltaT || FrameDelta.Delta(1f) != 0f)
                throw new InvalidDataException("Clock retained after release.");
        }
        Console.WriteLine("Frame clock passed two owners, rejection, compaction, updates, floor and release.");
    }
}
