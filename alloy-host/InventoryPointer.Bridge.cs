#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Ui;

namespace CX.Framework
{
    // The primary HUD publishes its current stock panel state even with
    // the backpack closed. Read it from the attached player only.
    internal static class StandaloneStockPanels
    {
        internal static bool? Modal => CX.Services.Inventory.InventoryService.PanelInput?.Modal;
    }
}

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        private bool _modal;
        internal bool Modal
        {
            get => _modal;
            set
            {
                if (_modal == value) return;
                _modal = value;
                if (value && ReferenceEquals(InventoryService.StandaloneInput, this))
                    InventoryService.StandalonePointerLost();
            }
        }
    }

    public sealed unsafe partial class InventoryService
    {
        internal static InventoryInput? PanelInput => _viewAttached ? StandaloneInput : null;

        // A covering panel can take the release without an OS focus change.
        // The sticky capture window and the main window share one model.
        internal static void StandalonePointerLost()
        {
            if (!_viewAttached) return;
            StandaloneInput?.LosePointer();
            StandaloneInput?.InteractionFacts(false, false, default);
            UiHost.ReleaseInventoryGrab(_window!);
            UiHost.ReleaseInventoryGrab(_carry.Win!);
            UiHost.ReleaseInventoryGrab(_goldState.Win!);
            _window!.OnFocusLost?.Invoke();
            _goldState.Win!.OnFocusLost?.Invoke();
            AssociatePointerLost();
        }

        internal static void AssociatePointerLost()
        {
            if (_associate is not { } other) return;
            UiHost.ReleaseInventoryGrab(other.Surface);
            other.Surface.OnFocusLost?.Invoke();
        }

        internal static bool OwnsStandaloneWindow(Window? window) =>
            _viewAttached && window != null && (window == _window || window == _goldState.Win);

        internal static bool StandaloneHit(int x, int y) => OwnsStandaloneWindow(UiHost.HitTest(x, y));
        internal static bool PlayerBagHit(int x, int y) =>
            PlayerPresented && _inv.Open && !_goldState.Win!.SuppressChords && UiHost.HitTest(x, y) == _window;

        internal static bool SuspendedForInput(Window window) =>
            window == _associate?.Surface ? !AssociatePresented :
            window == _goldState.Win ? InventorySuspended || Native.ModalPanelUp() :
            (window == _window || window == _carry.Win) && InventorySuspended;

        internal static bool AssociatePresented => _associate != null && GameGate.InGame;

        internal static bool PlayerPresented => _viewAttached && InventoryVisible;
    }
}

namespace CX.Ui
{
    public static partial class UiHost
    {
        internal static void ReleaseWindowGrab(Window window) => _grab.ClearWindow(window);
        internal static void ReleaseInventoryGrab(Window window) => ReleaseWindowGrab(window);

        // Read the actual owner using the same native plan as DispatchText.
        internal static Window? InventoryKeyboardOwner()
        {
            int count = _windows.Count;
            if (count == 0) return null;
            Span<RustUiWindowRow> rows = count <= StackRows ? stackalloc RustUiWindowRow[count] : new RustUiWindowRow[count];
            Fill(rows, Read.Walk);
            return Top(rows, RustHost.UiPlanKeyboardOwner);
        }
    }
}
#endif