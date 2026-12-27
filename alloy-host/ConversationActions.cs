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