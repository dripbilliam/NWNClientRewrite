#if NWNANALOG_STANDALONE
using CX.Framework;
using System.Runtime.InteropServices;

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        private (int Associate, int AllInteract)? _control;

        internal void ControlFacts(int associate, int allInteract)
        {
            ResetControl();
            if (!HasPlayerRepository || (uint)associate > ushort.MaxValue)
                throw new InvalidDataException("Invalid inventory control facts.");
            _control = (associate, allInteract);
        }

        internal void ResetControl() => _control = null;

        internal void CloseForPossession()
        {
            if (!HasPlayerRepository || !ReferenceEquals(InventoryService.PanelInput, this))
                throw new InvalidOperationException("Retired possession inventory.");
            var call = RustHost.InventoryPossess(Repository, PlayerId);
            InventoryService.SetStandaloneVisible(call.Show != 0, call.Notify != 0);
        }

        internal bool Toggle(bool keyDown, out RustHost.InventoryVisibility call)
        {
            if (!HasPlayerRepository || _control is not { } facts)
                throw new InvalidOperationException("Missing inventory control facts.");
            return RustHost.InventoryToggle(Repository, PlayerId, facts.Associate, facts.AllInteract, keyDown, out call);
        }
    }

    public sealed unsafe partial class InventoryService
    {
        internal static bool ToggleStandalone(bool keyDown)
        {
            var input = PanelInput ?? throw new InvalidOperationException("Inventory view retired.");
            bool consumed = input.Toggle(keyDown, out var call);
            if (call.Called != 0) SetStandaloneVisible(call.Show != 0, call.Notify != 0);
            return consumed;
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [StructLayout(LayoutKind.Sequential)]
        internal struct InventoryVisibility
        {
            internal byte Called, Show, Notify;
        }

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_toggle(InventoryRepository view, uint owner, uint player,
            int associate, int allInteract, byte keyDown, out InventoryVisibility call);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_possess(InventoryRepository view, uint player,
            out InventoryVisibility call);

        internal static InventoryVisibility InventoryPossess(InventoryRepository view, uint player)
        {
            if (cxrs_inv_repository_possess(view, player, out var call) != 0 || call.Called == 0)
                throw new InvalidOperationException("CX rejected the possession inventory.");
            return call;
        }

        internal static bool InventoryToggle(InventoryRepository view, uint player, int associate, int allInteract,
            bool keyDown, out InventoryVisibility call) =>
            cxrs_inv_repository_toggle(view, view.Owner, player, associate, allInteract, (byte)(keyDown ? 1 : 0), out call) switch
            {
                1 => true,
                0 => false,
                -2 => throw new InvalidOperationException("CX inventory disabled or detached."),
                _ => throw new InvalidDataException("CX rejected inventory toggle inputs.")
            };
    }
}
#endif