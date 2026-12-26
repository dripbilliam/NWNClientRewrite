#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;

namespace CX.Framework;

public static unsafe partial class RustHost
{
    // cx_core::alloy::db::EditSelectionRange. Rust supplies (0, 0) for no selection.
    [StructLayout(LayoutKind.Sequential)]
    private struct EditSelectionRange
    {
        public byte HasSelection, Pad0, Pad1, Pad2;
        public int Lo, Hi;
    }

    [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_p17_db_edit_selection_range(int anchor, int caret, int total,
        out EditSelectionRange range);

    internal static (int From, int To) EditRange(int anchor, int caret, int total)
    {
        if (cxrs_p17_db_edit_selection_range(anchor, caret, total, out var range) == 0)
            throw new InvalidOperationException("CX rejected the document selection query.");
        return (range.Lo, range.Hi);
    }
}
#endif