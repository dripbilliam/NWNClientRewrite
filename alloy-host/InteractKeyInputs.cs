using CX.Framework;
using CX.Services.Camera;
using CX.Services.Interact;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal static partial class WindowInputs
{
    // The area and controlled actor were validated by CurrentInteract. CX's
    // in-world gate keeps the world available while the HUD is hidden.
    internal static IChordConsumer? InteractChord(int code, bool gameplay, bool focused, bool typing,
        bool modal, bool nuiEditing)
    {
        if (!gameplay || !GameGate.InWorld ||
            RustHost.UiWindowChordGateClear(focused, UiHost.AnyKeyboardOwner, UiHost.AnySuppressChords,
                nuiEditing, typing, modal) == 0) return null;

        var chord = UiHost.ResolveChord(code);
        return chord == InteractInput.Chord && PhotoModeService.Active ? null : chord;
    }

    internal static bool FireInteract(int code, bool repeat)
    {
        if (code > 0) return InteractInput.KeyDown(code, repeat);
        // UiInputService.CbMouseDown leaves unclaimed buttons with the game
        // after the winning chord fires. Interact ignores mouse modifiers.
        InteractInput.Chord.FireMouse(-code, 0);
        return false;
    }
}
