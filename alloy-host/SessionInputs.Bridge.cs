#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Ui;
using CX.Services.Inventory;

namespace NWNAnalog.AlloyHost;

// The client supplies session and panel facts. UiHost owns all GameGate writes,
// including the transition that clears server policy on module departure.
internal static partial class WindowInputs
{
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_ui_host_window_inputs(
        [MarshalAs(UnmanagedType.U1)] bool guiAttached,
        [MarshalAs(UnmanagedType.U1)] bool modulePresent, [MarshalAs(UnmanagedType.U1)] bool modal,
        [MarshalAs(UnmanagedType.U1)] bool hudHidden, [MarshalAs(UnmanagedType.U1)] bool mainMenu,
        [MarshalAs(UnmanagedType.U1)] bool optionsShown);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_ui_host_release_session_inputs();

    internal static void PublishSession(bool modulePresent, bool modal = false, bool hudHidden = false,
        bool mainMenu = false, bool optionsShown = false)
    {
        if (!_frameBound) throw new InvalidOperationException("Session input requires the live CX window.");
        if (modulePresent && mainMenu || optionsShown && (!modulePresent || !modal))
            throw new ArgumentException("Invalid session or panel lifetime.");
        bool gearVisible = UiHostService.GearVisible;
        bool inventoryVisible = InventoryService.PlayerPresented;
        bool associateVisible = InventoryService.AssociatePresented;
        if (cxrs_ui_host_window_inputs(_guiBound && CX.Alloy.GuiPass.Capturing,
            modulePresent, modal, hudHidden, mainMenu, optionsShown) != 1)
            throw new InvalidOperationException("CX rejected the standalone session inputs.");
        UiHostService.RefreshGateForDbFrame();
        // Existing grabs bypass the new event's hit plan.
        if (gearVisible && !UiHostService.GearVisible) UiHostService.CancelGearInput();
        if (inventoryVisible && !InventoryService.PlayerPresented) InventoryService.StandalonePointerLost();
        else if (associateVisible && !InventoryService.AssociatePresented) InventoryService.AssociatePointerLost();
    }

    internal static void ReleaseSession()
    {
        if (cxrs_ui_host_release_session_inputs() != 1)
            throw new InvalidOperationException("CX rejected the standalone session release.");
        UiHostService.RefreshGateForDbFrame();
        UiHostService.ReleaseGearSession();
    }
}
#endif
