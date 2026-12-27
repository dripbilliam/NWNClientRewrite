#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    private static (uint Owner, uint Id, string Name, string Portrait)? _incomingSpeaker;

    private static (string Name, string Portrait) IncomingSpeaker(uint owner, uint speaker)
    {
        if (_incomingSpeaker is not { } current || current.Owner != owner || current.Id != speaker)
            throw new InvalidOperationException("No matching dialog speaker.");
        return (current.Name, current.Portrait);
    }

    private static void RequireDialogWindow()
    {
        if (!StandaloneActive || _window == null || !GameGate.InModule || !GuiPass.Capturing ||
            _incomingSpeaker.HasValue)
            throw new InvalidOperationException("Retired or busy dialog window.");
    }

    internal static bool EntryStandalone(uint owner, uint speaker, byte[] body, string name, string portrait)
    {
        RequireDialogWindow();
        ArgumentNullException.ThrowIfNull(body);
        ArgumentNullException.ThrowIfNull(name);
        ArgumentNullException.ThrowIfNull(portrait);
        if (portrait.Length > 16 || portrait.Contains('\0') || !System.Text.Ascii.IsValid(portrait))
            throw new ArgumentException("Invalid dialog portrait.");
        int previous = _contentGen;
        _incomingSpeaker = (owner, speaker, name, portrait);
        try { DialogMessages.Entry(owner, speaker, body); }
        finally { _incomingSpeaker = null; }
        if (_engineOwns)
        {
            if (!StandaloneStock || !_open || _visible || _frame != null || _dialogId != owner || _pageId != 0 ||
                _replies.Length != 0 || _window!.SuppressChords)
                throw new InvalidOperationException("CX did not publish the stock entry exclusively.");
            return false;
        }
        if (!_open || !_visible || _dialogId != owner || _contentGen == previous)
            throw new InvalidOperationException("CX did not publish the incoming dialog entry.");
        return true;
    }

    internal static void RepliesStandalone(byte[][] lines, ReadOnlySpan<uint> ids, int old, uint page, int more)
    {
        RequireDialogWindow();
        if (!StandaloneStock && !_visible) throw new InvalidOperationException("No current dialog entry.");
        var previous = _replies;
        DialogMessages.Replies(lines, ids, old, page, more);
        if (ReferenceEquals(previous, _replies) || !_open || _pageId != page ||
            (_engineOwns && (_visible || _frame != null || _window!.SuppressChords)))
            throw new InvalidOperationException("CX did not publish the incoming reply page.");
    }
}
#endif