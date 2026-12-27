using CX.Framework;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    internal readonly ref partial struct StockReplyRows
    {
        // The two texts can be supplied directly from the installed conversation.
        internal static void Check(string first, string second)
        {
            if (Current.Length != 0) throw new InvalidDataException("Rows before the first dialog.");
            var offered = new StockReplyRows(MakeReplies([first, second], [0, 1], 0));
            var next = new StockReplyRows(MakeReplies([second], [1], 0));
            var history = new StockReplyRows(MakeReplies([second, first], [0xfffffffe, 0x80000008], 1));
            var end = new StockReplyRows(MakeReplies([], [], 0));

            if (offered.Length != 2 || !ReferenceEquals(first, offered.Text(0)) ||
                !ReferenceEquals(second, offered.Text(1)) || !offered.Selectable(0) || !offered.Selectable(1) ||
                offered.ServerIndex(0) != 0 || offered.ServerIndex(1) != 1 ||
                next.Length != 1 || next.ServerIndex(0) != 1 || !ReferenceEquals(next.Text(0), second) ||
                !next.Selectable(0) || history.Length != 2 || !history.Selectable(0) || history.Selectable(1) ||
                history.ServerIndex(0) != 0xfffffffe || history.ServerIndex(1) != 0x80000008 ||
                end.Length != 1 || !end.Selectable(0) || end.ServerIndex(0) != uint.MaxValue ||
                end.Text(0) != EndDialogLabel || Current.Length != 0)
                throw new InvalidDataException("CX dialog reply rows changed.");
            try { _ = next.Text(1); throw new InvalidDataException("Read past the new page."); }
            catch (IndexOutOfRangeException) { }
            Console.WriteLine("CX dialog rows passed: two offers, next page, history, local End and bounds.");

            // No game GUI is available in this process. Test the upstream gate
            // and its dispatch directly, without manufacturing a GUI pointer.
            var callbacks = MakeCallbacks();
            RustHost.DialogRegisterCallbacks(in callbacks);
            try
            {
                byte reason = RustHost.DialogPaintBlocked(0, hasAtlas: true);
                RustHost.DialogDispatchShowEntry(0, 0, 0, 0);
                RustHost.DialogDispatchShowReplies(0, 0, 0, 0, 0, 0, 0);
                if (reason != 1 || !_engineOwns || _open || Current.Length != 0)
                    throw new InvalidDataException("Unexpected original-game dialog dispatch without a GUI.");
                Console.WriteLine("CX original dispatch: no GUI, stock selected, no published rows.");
            }
            finally { RustHost.DialogRegisterCallbacks(default); }
        }
    }
}