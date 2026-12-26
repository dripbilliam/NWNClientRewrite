using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static unsafe nint GobSlot(nint shell, int slot)
    {
        int logical = SeamVtables.Logical(SeamTable.Gob, slot);
        int physical = SeamVtables.Order(SeamTable.Gob).IndexOf((short)logical);
        if (logical < 0 || physical < 0 || shell == 0 || (*(nint**)shell)[physical] == 0)
            throw new InvalidOperationException($"Missing CX Gob callback slot {slot}.");
        return (*(nint**)shell)[physical];
    }
}
