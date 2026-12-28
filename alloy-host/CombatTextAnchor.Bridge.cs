#if NWNANALOG_STANDALONE
using CX.Services.CombatText;

namespace CX.Services.Nameplate;

internal static partial class WindowPlateInputs
{
    // ID reuse is legal between capture and draw. Only the current frame
    // can lend the point, visibility and position for the recorded target.
    internal static PlateObject? GameObject(FloatyTable.Slot slot)
        => slot.Identity is { } key
            ? TargetDisclosure.Borrow(Area, slot.Id, key.NativeLifetime, key.KnownLifetime, key)
            : null;
}
#endif
