namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    // Keep Reply private. Borrow one page for the duration of a stock panel update.
    internal readonly ref partial struct StockReplyRows
    {
        private readonly ReadOnlySpan<Reply> _rows;
        private StockReplyRows(ReadOnlySpan<Reply> rows) => _rows = rows;

#if NWNANALOG_STANDALONE
        internal static StockReplyRows Current => StandaloneStock ? new(_replies) : default;
#else
        internal static StockReplyRows Current => new(StockReplies);
#endif
        internal int Length => _rows.Length;
        internal string Text(int row) => _rows[row].Text;
        internal uint ServerIndex(int row) => _rows[row].ServerIndex;
        internal bool Selectable(int row) => _rows[row].Selectable;
    }
}