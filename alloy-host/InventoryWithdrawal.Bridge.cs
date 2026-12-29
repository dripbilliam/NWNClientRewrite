#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Services.Inventory;

internal sealed partial class InventoryWindow
{
    // Membership ends before the icon is released and sometimes before
    // another item with the same numeric ID arrives in the same update.
    internal void WithdrawStandaloneItem(uint oid)
    {
        if (_tip.Key is uint key && key == oid) _tip.Cut();
        if (oid == _lastClickOid) _lastClickOid = InventoryModel.Invalid;
        if (oid == _dragOid && (_grab.Phase == RustHost.InvGrabPressed || Dragging))
            CancelGrab();
    }
}
#endif