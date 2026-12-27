#if NWNANALOG_STANDALONE
using NWNAnalog.AlloyHost;

namespace CX.Services.Chat;

public sealed unsafe partial class ChatService
{
    internal static void OpenWindowTell(ChatConnection input, string displayName, bool account)
    {
        if (input != WindowSender) throw new InvalidOperationException("Retired chat sender.");
        if (displayName.Length == 0) return;
        string name = ChatConnection.ByteText(displayName);
        StartTellTo(name, account ? input.AccountId(name) : input.Resolve(displayName), nameIsPlayer: account);
    }

    private static void SendWindowReply(uint player, string account, uint creature)
    {
        var input = WindowSender ?? throw new InvalidOperationException("Missing chat connection.");
        input.Events.Enqueue(("reply", unchecked((int)player), creature, CX.Framework.Native.EngineText(account), ""));
    }

    private static void SendWindowFeedback(int type)
    {
        var input = WindowSender ?? throw new InvalidOperationException("Missing chat connection.");
        input.Events.Enqueue(("feedback", type, -1, "", ""));
    }

    private static void SendWindowParty(uint objectId, int action)
    {
        var input = WindowSender ?? throw new InvalidOperationException("Missing chat connection.");
        switch (action)
        {
            case PartyActionInvite: input.Invite(objectId); break;
            case PartyActionAccept: input.Events.Enqueue(("accept", 0, objectId, "", "")); break;
            default: throw new InvalidDataException("Unknown CX party operation.");
        }
    }

    // Only the current admitted connection can receive CX's final outputs.
    private static ChatConnection? WindowSender => _session switch
    {
        null => null,
        { Area: true } live => live.Input,
        _ => throw new InvalidOperationException("Retired chat sender.")
    };
}
#endif