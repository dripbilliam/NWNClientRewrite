using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // CX asks to deactivate the game's Options panel synchronously on release.
    // Return that request to the very same live window event.
    private static bool _resumeOptions;

    internal static void RequestOptionsResume() => _resumeOptions = true;

    internal static int MenuPointer(int x, int y, int button, int pressed, int clicks, int wheel, int gui, int* flags)
    {
        try
        {
            if (flags == null || button is < 0 or > 5 || clicks is < 1 or > 2 ||
                wheel is < -1 or > 1 || (button != 0 && wheel != 0))
                throw new ArgumentException("Invalid Options pointer.");
            var under = new UiInputService.PointerUnder(false, InputBit(gui), UiMenuInput.MenuWindowAt(x, y));
            bool down = InputBit(pressed);
            UiInputService.PointerOutcome outcome;
            _resumeOptions = false;
            if (wheel != 0) outcome = UiInputService.RouteWheel(wheel, x, y, under);
            else if (button == 0)
            {
                if (UiHost.HoverToFocus) UiInputService.HoverMoved(x, y, under);
                outcome = UiInputService.RouteMotion(x, y, under);
            }
            else if (down)
            {
                UiHost.Clicks = (byte)clicks;
                outcome = UiInputService.RoutePress((byte)button, x, y, under);
            }
            else outcome = UiInputService.RouteRelease((byte)button, x, y, under);
            *flags = (outcome == UiInputService.PointerOutcome.Taken ? 1 : 0) | (_resumeOptions ? 2 : 0);
            return 0;
        }
        finally { _resumeOptions = false; }
    }

    private static bool InputBit(int bit) => bit switch
    {
        0 => false, 1 => true, _ => throw new InvalidDataException("Bad quickbar input flag.")
    };
}
