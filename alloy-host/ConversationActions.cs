using CX.Services.Dialog;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // DialogService owns all display and selection state. The input receipt
    // prevents a callback from acting on a later page with reused wire IDs.
    private readonly record struct DialogAction(int Serial, uint Owner, uint Page, uint Reply, byte Abort, bool Local);
    private static DialogAction? _dialogAction;
    private static int _dialogSerial;

    private static void DropDialogInput()
    {
        _dialogAction = null;
        _dialogSerial = 0;
#if NWNANALOG_STANDALONE
        _dialogPage = null;
#endif
    }

#if NWNANALOG_STANDALONE
    // A refusal carries only the receipt and page. Retain the delivered bytes and
    // own a copy of the borrowed IDs so CX can process the same reply message.
    private sealed record DialogPage(int Serial, uint Page, byte[][] Lines, uint[] Ids, int Old, int More);
    private static DialogPage? _dialogPage;

    internal static void DeliverDialogPage(LiveArea area, int serial, uint page, byte[][] lines,
        ReadOnlySpan<uint> ids, int old, int more)
    {
        _dialogPage = null;
        DialogService.RepliesStandalone(lines, ids, old, page, more);
        if (DialogService.StandaloneStock) area.SetConversationReplies(DialogService.StockReplyRows.Current);
        _dialogPage = new(serial, page, lines, ids.ToArray(), old, more);
        _dialogSerial = serial;
    }

    // Only an accepted input to this exact CX node can complete a local End.
    // The service clears its node kind synchronously when it closes.
    private static DialogAction? OpenDialogEnd()
    {
        if (_dialogPage is { } receipt && DialogService.OpenLocalEnd is { } node && node.Page == receipt.Page)
            return new(receipt.Serial, node.Owner, node.Page, 0, 0, true);
        return null;
    }

    private static void FinishDialogEnd(DialogAction? pending)
    {
        if (pending is { } end && _dialogSerial == end.Serial && !DialogService.StandaloneOpen)
            PublishDialogAction(end.Owner, end.Page, 0, 0, true);
    }

    internal static bool RouteHudPointer(CX.Services.Inventory.InventoryInput? input,
        int button, bool down, int x, int y, int wheel, bool nui, bool gui)
        => HudOutcome(input, button, down, x, y, wheel, nui, gui) == CX.Ui.UiInputService.PointerOutcome.Taken;

    internal static CX.Ui.UiInputService.PointerOutcome HudOutcome(CX.Services.Inventory.InventoryInput? input,
        int button, bool down, int x, int y, int wheel, bool nui, bool gui)
    {
        var end = OpenDialogEnd();
        var outcome = HudPointer.RouteOutcome(input, button, down, x, y, wheel, nui, gui);
        if (outcome == CX.Ui.UiInputService.PointerOutcome.Taken) FinishDialogEnd(end);
        return outcome;
    }

    internal static bool DialogKey(uint key, bool shift, bool ctrl, bool alt, bool foreground, bool chatOwnsKey,
        CX.Ui.UiInputService.EscUnder under = default)
    {
        if (key == 0 || !foreground || chatOwnsKey) return false;
        int mods = WindowFieldKeys.Modifiers(shift, ctrl, alt);
        var end = OpenDialogEnd();
        if (!DialogService.StandaloneVisible && !DialogService.StandaloneStock) return false;
        bool handled = DialogService.DispatchWindowKey(key, mods, under);
        if (handled) FinishDialogEnd(end);
        return handled;
    }

    private static void RejectDialogPage(int serial, uint page)
    {
        if (_dialogPage is not { } current || serial != current.Serial || current.Page != page ||
            _dialogAction.HasValue)
            throw new InvalidOperationException("No matching delivered dialog reply.");
        if (DialogService.StandaloneOpen || !(DialogService.StandaloneVisible || DialogService.StandaloneStock))
            return;
        DialogService.RepliesStandalone(current.Lines, current.Ids, current.Old, page, current.More);
    }
#endif

    internal static void PickStockReply(int row)
    {
#if NWNANALOG_STANDALONE
        var end = OpenDialogEnd();
#endif
        DialogService.StockPick(row);
#if NWNANALOG_STANDALONE
        FinishDialogEnd(end);
#endif
    }

    private static void CloseCurrentDialog(LiveArea area)
    {
        try
        {
            area.CloseConversation();
            DialogService.CloseStandalone();
        }
        finally { DropDialogInput(); }
    }

    private static void DeliverDialogEvent(LiveArea area, Span<long> fields, in DialogAction next)
    {
        _dialogAction = null;
        WriteDialogEvent(fields, in next);
        if (!next.Local) return;
        if (DialogService.StandaloneStock) CloseCurrentDialog(area);
        else DropDialogInput(); // CX has already initiated the fade.
    }

    internal static void PublishDialogReply(uint owner, uint reply, byte abort, uint page)
        => PublishDialogAction(owner, page, reply, abort, false);

    private static void PublishDialogAction(uint owner, uint page, uint reply, byte abort, bool local)
    {
        if (_dialogAction.HasValue || _dialogSerial <= 0)
            throw new InvalidOperationException("No current conversation input receipt.");
        _dialogAction = new(_dialogSerial, owner, page, reply, abort, local);
    }

    private static void WriteDialogEvent(Span<long> fields, in DialogAction next)
    {
        fields[0] = next.Serial;
        fields[1] = next.Owner;
        fields[2] = next.Page;
        fields[3] = next.Reply;
        fields[4] = next.Abort;
        fields[5] = next.Local ? 1 : 0;
    }
}