using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Dialog;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    internal static void CheckKeyOutput(LiveArea area, int serial, uint owner, uint page, uint reply, bool abort)
    {
        var action = _dialogAction ?? throw new InvalidDataException("No keyboard output.");
        Span<long> fields = stackalloc long[6];
        DeliverDialogEvent(area, fields, in action);
        if (!fields.SequenceEqual([serial, owner, page, reply, abort ? 1L : 0L, 0L]) || _dialogAction != null)
            throw new InvalidDataException("Unexpected keyboard output.");
        CheckServerDismissal(area);
    }

    internal static void CheckEndOutput(LiveArea area, int serial, uint owner, uint page, bool offered)
    {
        var result = _dialogAction ?? throw new InvalidDataException("No end result for the current client.");
        Span<long> fields = stackalloc long[6];
        DeliverDialogEvent(area, fields, in result);
        if (!fields.SequenceEqual([serial, owner, page, offered ? uint.MaxValue : 0L, 0L, offered ? 0L : 1L]) ||
            _dialogAction.HasValue || (_dialogPage != null) != offered || _dialogSerial != (offered ? serial : 0))
            throw new InvalidDataException("Local and server end actions crossed.");
        if (offered) CloseCurrentDialog(area); // The server has acknowledged the explicit offer.
        if (_dialogAction != null || _dialogPage != null || _dialogSerial != 0)
            throw new InvalidDataException("Close retained an old input.");
    }

    internal static void CheckServerDismissal(LiveArea area)
    {
        CloseCurrentDialog(area);
        CloseCurrentDialog(area);
        if (_dialogAction.HasValue || _dialogPage != null || _dialogSerial != 0)
            throw new InvalidDataException("Server close published a local action.");
    }

    internal static void CheckDialogChoice(int version, uint owner, uint page, uint reply, string source, Action choose)
    {
        if (_dialogAction != null || _dialogSerial != version || version <= 0)
            throw new InvalidDataException("Unexpected dialog receipt before selection.");

        static void ExpectRefusal(int serial, uint page)
        {
            try { RejectDialogPage(serial, page); }
            catch (InvalidOperationException e) when (e.Message == "No matching delivered dialog reply.") { return; }
            throw new InvalidDataException("Restored replies without a matching delivery.");
        }

        Span<long> fields = stackalloc long[6];
        for (int attempt = 0; attempt < 2; attempt++)
        {
            choose();
            var action = _dialogAction ?? throw new InvalidDataException("CX did not submit the selected reply.");
            ExpectRefusal(version, page); // Still in the queue.
            _dialogAction = null;
            WriteDialogEvent(fields, in action);
            if (!fields.SequenceEqual([version, owner, page, reply, 0L, 0L]))
                throw new InvalidDataException("CX replied with a stale or different server offer.");
            if (attempt == 1) break;

            ExpectRefusal(version - 1, page);
            ExpectRefusal(version, page ^ 1u);
            if (DialogService.StandaloneOpen) throw new InvalidDataException("Reopened on a stale refusal.");
            RejectDialogPage(version, page);
            RejectDialogPage(version, page); // Already restored.
            if (!DialogService.StandaloneOpen || _dialogAction != null || _dialogSerial != version)
                throw new InvalidDataException("Reply refusal did not restore the same offer.");
        }
        Console.WriteLine($"CX dialog output {source} {string.Join(' ', fields.ToArray())}");
        DropDialogInput();
        ExpectRefusal(version, page);
        Console.WriteLine($"CX dialog retry {source} page={page} receipt={version} stale=refused cleared=True");
    }

    // WorldSessionCheck has already built the same live CX object slots.
    internal static void CheckDialogPanel(SeamRegistry registry, Action<LiveArea> exercise)
    {
        if (NewAurObject != null) throw new InvalidDataException("Unexpected object factory owner.");
        var area = new LiveArea();
        BindObjectFactory(registry);
        try { exercise(area); }
        finally
        {
            try { area.CloseConversation(); }
            finally { NewAurObject = null; }
        }
    }
}

internal sealed partial class LiveArea
{
    internal void CheckStockPage(Action present, bool ending = false)
    {
        var rows = DialogService.StockReplyRows.Current;
        // The first presentation can upload a new atlas. The second must sample it.
        for (int frame = 0; frame < 2; ++frame)
        {
            RequestConversationView();
            present();
            ConversationPresented();
        }

        static int Drawn(DbId id)
        {
            var text = TextObjects.Of(id);
            if (text?.Font is not { Atlas: > 0 } font || TextAtlas.VkImage((int)font.Atlas).IsNull ||
                text.QuadVerts <= 0)
                throw new InvalidDataException($"CX dialog text missing atlas or vertices for {text?.Font?.Name}.");
            return text.QuadVerts;
        }
        if (ConversationDraws <= 0 || rows.Length == 0 || _conversationLines.Count < rows.Length)
            throw new InvalidDataException("Incomplete CX stock dialog view.");
        int title = Drawn(_conversationName), entry = Drawn(_conversationEntry.Text);
        int replies = Drawn(_conversationReply.Text), numbers = Drawn(_conversationReply.Numbers);
        for (int i = 0; i < rows.Length; ++i)
        {
            var (x, y) = ConversationPoint(i);
            if (x < 0 || y < 0 || ConversationHit(x, y) != i)
                throw new InvalidDataException($"Installed conversation row {i} missed its native pick.");
        }
        if (ending) return;
        Console.WriteLine($"CX stock panel page={DialogService.StockEntry.Page} rows={rows.Length} draws={ConversationDraws} vertices={title},{entry},{replies},{numbers} picks=matched");
    }

    internal void CheckStockRetirement()
    {
        var panel = _conversationPanel;
        var title = _conversationName;
        var reply = _conversationReply.Text;
        var scene = _conversationScene;
        var camera = _conversationCamera;
        var point = ConversationPoint(0);
        CloseConversation();
        if (SceneDb.Objects.Valid(panel) || SceneDb.Objects.Valid(title) || SceneDb.Objects.Valid(reply) ||
            SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) || ConversationDraws != 0 ||
            ConversationCaptured || ConversationHit(point.X, point.Y) != -2)
            throw new InvalidDataException("Retired stock dialog still owns a model, view or hit.");
    }
}