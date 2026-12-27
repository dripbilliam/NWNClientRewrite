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

    // Only the current admitted connection can receive CX's final outputs.
    private static ChatConnection? WindowSender => _session switch
    {
        null => null,
        { Area: true } live => live.Input,
        _ => throw new InvalidOperationException("Retired chat sender.")
    };
}
#endif