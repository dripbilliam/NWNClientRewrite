using System.Runtime.InteropServices;
using CX.Services.Dialog;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static bool _observeConversation;

    private static void StartDialog(ChatConnection chat, uint escape, uint copy)
    {
        if (DialogService.StandaloneActive) return;
        _observeConversation = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_CONVERSATION_CHECK") == "1";
#if NWNANALOG_STANDALONE
        DialogService.AttachWindow(_log!, CX.Alloy.AlloyRenderer.PoseHooks, PublishDialogReply);
#else
        DialogService.InstallStandalone(_log!, escape, copy,
            PublishDialogReply,
            // In stock mode Copy has the original message bytes instead
            // of the UiHost text selection. CX parses its own color grammar.
            text => chat.Clipboard = DialogService.StandaloneStock
                ? string.Concat(CX.Services.Chat.Core.ColorRunParser.Parse(text).Select(run => run.Text)) : text,
            (owner, page) => PublishDialogAction(owner, page, 0, 0, true));
#endif
    }

    private static void ReleaseDialog()
    {
        try
        {
            try { _area?.CloseConversation(); }
            finally { if (DialogService.StandaloneActive) DialogService.ReleaseStandalone(); }
        }
        finally { DropDialogInput(); _observeConversation = false; }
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
            DropDialogInput();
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
            DeliverDialogPage(_area!, serial, page, texts, new ReadOnlySpan<uint>(indices, count), old, more);
#else
            var texts = new string[count];
            for (int i = 0; i < count; ++i) texts[i] = ChatConnection.ByteText(Text(lines[i]));
            DialogService.RepliesStandalone(texts, new ReadOnlySpan<uint>(indices, count).ToArray(), old, page, more);
            if (DialogService.StandaloneStock) _area!.SetConversationReplies(DialogService.StockReplyRows.Current);
            _dialogSerial = serial;
#endif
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
#if NWNANALOG_STANDALONE
            RejectDialogPage(serial, page);
#else
            if ((DialogService.StandaloneVisible || DialogService.StandaloneStock) && !DialogService.StandaloneOpen)
                DialogService.RejectedStandalone(page);
#endif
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
            DropDialogInput();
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
            WriteDialogEvent(new Span<long>(fields, 6), in next);
            if (next.Local)
            {
                if (DialogService.StandaloneStock)
                {
                    _area!.CloseConversation();
                    DialogService.CloseStandalone();
                }
                DropDialogInput();
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
