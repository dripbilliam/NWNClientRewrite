#if NWNANALOG_STANDALONE
using CX.Engine;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    internal static (uint Owner, uint Page, string Name, string Body, string Portrait) StockEntry
        => StandaloneStock ? (_dialogId, _pageId, _speakerName, _npcText, _portraitResref)
            : throw new InvalidOperationException("No stock dialog entry.");

    internal static void StockPick(int row)
    {
        if (StandaloneStock && _open) Select(row);
    }

    // The original game would receive these records through its GUI hooks.
    // Rust has already chosen the owner and notified Interact. Lend the
    // returned records to the same message handlers while they remain pinned.
    internal static void ReceiveStockEntry(in ExoStringRec text, uint owner, uint speaker)
    {
        if (!_engineOwns) return;
        Close();
        _portraits?.SetImage(null);
        delegate* unmanaged[Cdecl]<nint, byte*, nuint, uint, uint, void> entry = &OnRustShowEntry;
        entry(0, text.Buf, text.Len, owner, speaker);
    }

    internal static void ReceiveStockReplies(int count, nint rows, nint ids, int old, uint page, int more)
    {
        if (!_engineOwns) return;
        delegate* unmanaged[Cdecl]<nint, int, nint, nint, int, uint, int, void> replies = &OnRustShowReplies;
        replies(0, count, rows, ids, old, page, more);
    }
}
#endif