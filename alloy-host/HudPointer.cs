#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Services.Inventory;
using CX.Ui;

namespace NWNAnalog.AlloyHost
{
    // The normal HUD and the independently revealed inventory are exclusive
    // event sources. CX owns hit order, grabs and release over other panels.
    internal static class HudPointer
    {
        internal static bool Revealed(InventoryInput input, int button, bool down, int x, int y, int wheel)
        {
            if (!input.HasPlayerRepository || !input.Revealed || input.Modal || !GameGate.InWorld || GameGate.InGame)
            {
                input.ClearWorld();
                return false;
            }
            return Route(input, button, down, x, y, wheel, nui: false, gui: false);
        }

        internal static bool Route(InventoryInput? input, int button, bool down, int x, int y, int wheel, bool nui, bool gui)
        {
            // A menu can receive the next press before a new inventory publication.
            if (nui || CX.Services.NuiItems.ItemMenuService.IsOpen)
            {
                input?.ReleaseOffer();
                input?.ClearWorld();
            }
            else
            {
                if (input?.CursorPixel != (x, y)) input?.ReleaseOffer();
                input?.BeginWorldDispatch(button, x, y, gui);
            }
            try { return Dispatch(input, button, down, x, y, wheel, nui, gui); }
            finally
            {
                input?.ClearWorld();
                if (button == 1 && !down) input?.ReleaseOffer();
            }
        }

        private static bool Dispatch(InventoryInput? input, int button, bool down, int x, int y, int wheel, bool nui, bool gui)
        {
            if (button is < 0 or > 5 || wheel is < -1 or > 1 || (button != 0 && wheel != 0))
                throw new InvalidDataException("Invalid HUD pointer event.");
            var under = new UiInputService.PointerUnder(nui, gui, MenuOurs: false);
            UiInputService.PointerOutcome outcome;
            if (wheel != 0) outcome = UiInputService.RouteWheel(wheel, x, y, under);
            else if (button == 0) outcome = UiInputService.RouteMotion(x, y, under);
            else if (down)
            {
                UiHost.Clicks = input?.Clicks ?? 1;
                outcome = UiInputService.RoutePress((byte)button, x, y, under);
            }
            else outcome = UiInputService.RouteRelease((byte)button, x, y, under);
            return outcome == UiInputService.PointerOutcome.Taken;
        }
    }
}

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        internal bool Revealed { get; private set; }
        internal int Clicks { get; private set; } = 1;
        internal int Modifiers { get; private set; }

        internal void PointerState(bool shift, bool ctrl, bool alt, int clicks, bool revealed)
        {
            ClearWorld();
            if (clicks is < 1 or > 2) throw new InvalidDataException("Invalid inventory click count.");
            Clicks = clicks;
            Modifiers = NWNAnalog.AlloyHost.WindowFieldKeys.Modifiers(shift, ctrl, alt);
            bool withdrawing = Revealed && !revealed;
            Revealed = revealed;
            if (withdrawing && ReferenceEquals(this, InventoryService.PanelInput) && !InventoryService.PlayerPresented)
                InventoryService.StandalonePointerLost();
        }
    }
}
#endif