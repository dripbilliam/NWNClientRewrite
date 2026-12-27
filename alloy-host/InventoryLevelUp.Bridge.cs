#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Services.Inventory;
using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost
{
    // A waiting page, the server's choices and Back may create different
    // ClassChoice views for a single level request in this area.
    internal sealed class InventoryLevelUp
    {
        private (uint Actor, long Request) _entered;
        private bool _starting;

        internal void Begin(uint actor, long request, InventoryInput? input, Action next)
        {
            if (_starting || request <= 0 || actor == InventoryModel.Invalid ||
                !ReferenceEquals(input, InventoryService.PanelInput) ||
                input != null && (input.PlayerId != actor || !input.HasPlayerRepository))
                throw new InvalidOperationException("Invalid inventory level-up admission.");
            if (_entered == (actor, request)) return;
            _starting = true;
            try
            {
                if (input == null) next();
                else input.CloseForLevelUp(actor, next);
                _entered = (actor, request);
            }
            finally { _starting = false; }
        }
    }
}

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        internal void CloseForLevelUp(uint actor, Action next)
        {
            var view = Repository;
            void RequireView()
            {
                if (PlayerId != actor || !ReferenceEquals(InventoryService.PanelInput, this) ||
                    !ReferenceEquals(_repository, view))
                    throw new InvalidOperationException("Retired level-up inventory.");
            }
            RequireView();
            RustHost.InventoryLevelClose(view, actor, () =>
            {
                RequireView();
                next();
                RequireView();
            });
        }
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate void LevelVisible(byte show, byte notify);
        [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
        private delegate void LevelNext();

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_levelup(InventoryRepository view, uint actor,
            LevelVisible visible, LevelNext next);

        internal static void InventoryLevelClose(InventoryRepository view, uint actor, Action next)
        {
            // Both delegates and the SafeHandle are borrowed only for this call.
            // Defer propagation until Rust has released the level-up guard.
            ExceptionDispatchInfo? failure = null;
            int result = cxrs_inv_repository_levelup(view, actor, (show, notify) =>
            {
                try { CX.Services.Inventory.InventoryService.SetStandaloneVisible(show != 0, notify != 0); }
                catch (Exception ex) { failure = ExceptionDispatchInfo.Capture(ex); }
            }, () =>
            {
                if (failure != null) return;
                try { next(); }
                catch (Exception ex) { failure = ExceptionDispatchInfo.Capture(ex); }
            });
            failure?.Throw();
            if (result != 0) throw new InvalidOperationException("CX rejected the level-up inventory owner.");
        }
    }
}
#endif