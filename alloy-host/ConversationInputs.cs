using System.Runtime.InteropServices;
using CX.Services.Dialog;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // DialogService owns all display and selection state. The input receipt
    // prevents a callback from acting on a later page with reused wire IDs.
    private readonly record struct DialogAction(int Serial, uint Owner, uint Page, uint Reply, byte Abort, bool Local);
    private static DialogAction? _dialogAction;
    private static int _dialogSerial;
    private static bool _observeConversation;

    private static void StartDialog(ChatConnection chat, uint escape, uint copy)
    {
        if (DialogService.StandaloneActive) return;
        _observeConversation = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_CONVERSATION_CHECK") == "1";
#if NWNANALOG_STANDALONE
        DialogService.AttachWindow(_log!, CX.Alloy.AlloyRenderer.PoseHooks);
#endif
        DialogService.InstallStandalone(_log!, escape, copy,
            (owner, reply, abort, page) => Publish(owner, page, reply, abort, false),
            // In stock mode Copy has the original message bytes instead
            // of the UiHost text selection. CX parses its own color grammar.
            text => chat.Clipboard = DialogService.StandaloneStock
                ? string.Concat(CX.Services.Chat.Core.ColorRunParser.Parse(text).Select(run => run.Text)) : text,
            (owner, page) => Publish(owner, page, 0, 0, true));

        static void Publish(uint owner, uint page, uint reply, byte abort, bool local)
        {
            if (_dialogAction.HasValue || _dialogSerial <= 0)
                throw new InvalidOperationException("No current conversation input receipt.");
            _dialogAction = new(_dialogSerial, owner, page, reply, abort, local);
        }
    }

    private static void ReleaseDialog()
    {
        try
        {
            try { _area?.CloseConversation(); }
            finally { if (DialogService.StandaloneActive) DialogService.ReleaseStandalone(); }
        }
        finally { _dialogAction = null; _dialogSerial = 0; _observeConversation = false; }
    }

    private static object? ConversationStats()
    {
        if (!_observeConversation || !DialogService.StandaloneActive) return null;
        if (!DialogService.StandaloneStock) return DialogService.StandaloneStats(_dialogSerial);
        var area = _area!;
        var entry = DialogService.StockEntry;
        var replies = DialogService.StockReplyRows.Current;
        var rows = new object[replies.Length];
        for (int i = 0; i < rows.Length; ++i)
        {
            var (x, y) = area.ConversationDraws > 0 ? area.ConversationPoint(i) : (-1, -1);
            rows[i] = new { id = replies.ServerIndex(i), selectable = replies.Selectable(i), x, y,
                hit = x >= 0 && y >= 0 && area.ConversationHit(x, y) == i };
        }
        return new
        {
            serial = _dialogSerial, visible = area.ConversationDraws > 0, open = DialogService.StandaloneOpen, stock = true,
            owner = entry.Owner, page = entry.Page, speakerName = entry.Name, text = entry.Body,
            portrait = entry.Portrait, draws = area.ConversationDraws, rows,
            entryView = area.ConversationViewport(true), replyView = area.ConversationViewport(false)
        };
    }

    private static void RequireDialog(int generation, long view, int serial)
    {
        Chat(generation, view);
        if (!DialogService.StandaloneActive || serial <= 0 || serial != _dialogSerial)
            throw new InvalidOperationException("Stale conversation input.");
    }

    [UnmanagedCallersOnly]
    public static int CxDialogEntry(int generation, long view, int serial, uint owner, uint speaker,
        byte* text, byte* name, byte* portrait)
    {
        try
        {
            Chat(generation, view);
            if (!DialogService.StandaloneActive || serial <= _dialogSerial)
                throw new InvalidOperationException("Stale conversation entry.");
            _dialogAction = null;
            // CX decides whether its own window or the installed stock panel takes the entry.
#if NWNANALOG_STANDALONE
            var body = WindowInputs.EncodeChat(Text(text));
#else
            var body = ChatConnection.ByteText(Text(text));
#endif
            if (DialogService.EntryStandalone(owner, speaker, body, Text(name), Text(portrait)))
                _area!.CloseConversation();
            else
            {
#if NWNANALOG_STANDALONE
                if (!DialogService.StandaloneStock || DialogService.StandaloneVisible)
                    throw new InvalidOperationException("CX did not release the overlay for this stock dialog.");
#endif
                var entry = DialogService.StockEntry;
                _area!.OpenConversation(entry.Body, entry.Name, entry.Portrait);
            }
            _dialogSerial = serial;
            if (_interact?.Active is { } input) ++input.Conversations;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxDialogReplies(int generation, long view, int serial, uint page, int old, int more,
        uint* indices, byte** lines, int count)
    {
        try
        {
            Chat(generation, view);
            if (!DialogService.StandaloneActive || _dialogSerial <= 0 || serial <= _dialogSerial ||
                old < 0 || count < old || more is not (0 or 1) || count != 0 && (indices == null || lines == null))
                throw new InvalidOperationException("Invalid conversation replies.");
            _dialogAction = null;
#if NWNANALOG_STANDALONE
            var texts = new byte[count][];
            for (int i = 0; i < count; ++i) texts[i] = WindowInputs.EncodeChat(Text(lines[i]));
            DialogService.RepliesStandalone(texts, new ReadOnlySpan<uint>(indices, count), old, page, more);
#else
            var texts = new string[count];
            for (int i = 0; i < count; ++i) texts[i] = ChatConnection.ByteText(Text(lines[i]));
            DialogService.RepliesStandalone(texts, new ReadOnlySpan<uint>(indices, count).ToArray(), old, page, more);
#endif
            if (DialogService.StandaloneStock) _area!.SetConversationReplies(DialogService.StockReplyRows.Current);
            _dialogSerial = serial;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxDialogReject(int generation, long view, int serial, uint page)
    {
        try
        {
            RequireDialog(generation, view, serial);
            if ((DialogService.StandaloneVisible || DialogService.StandaloneStock) && !DialogService.StandaloneOpen)
                DialogService.RejectedStandalone(page);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxDialogClose(int generation, long view)
    {
        try
        {
            Chat(generation, view);
            _area!.CloseConversation();
            DialogService.CloseStandalone();
            _dialogAction = null;
            _dialogSerial = 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxDialogHit(int generation, long view, int serial, int x, int y, int* hit)
    {
        try
        {
            RequireDialog(generation, view, serial);
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            *hit = DialogService.StandaloneStock ? (_area!.ConversationHit(x, y) >= -1 ? 1 : 0) :
                DialogService.StandaloneVisible && UiHost.HitTest(x, y) == DialogService.StandaloneWindow ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxDialogEvent(int generation, long view, long* fields)
    {
        try
        {
            Chat(generation, view);
            if (fields == null) throw new ArgumentNullException(nameof(fields));
            fields[0] = 0;
            if (_dialogAction is not { } next) return 0;
            _dialogAction = null;
            RequireDialog(generation, view, next.Serial);
            fields[0] = next.Serial;
            fields[1] = next.Owner;
            fields[2] = next.Page;
            fields[3] = next.Reply;
            fields[4] = next.Abort;
            fields[5] = next.Local ? 1 : 0;
            if (next.Local)
            {
                if (DialogService.StandaloneStock)
                {
                    _area!.CloseConversation();
                    DialogService.CloseStandalone();
                }
                _dialogSerial = 0;
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
