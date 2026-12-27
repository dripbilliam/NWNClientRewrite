namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // DialogService owns all display and selection state. The input receipt
    // prevents a callback from acting on a later page with reused wire IDs.
    private readonly record struct DialogAction(int Serial, uint Owner, uint Page, uint Reply, byte Abort, bool Local);
    private static DialogAction? _dialogAction;
    private static int _dialogSerial;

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