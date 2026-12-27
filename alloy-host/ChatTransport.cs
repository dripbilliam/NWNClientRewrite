using CX.Services.Chat.Core;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection
{
    internal int Sent, FocusEvents;

    public byte[] EngineBytes(string text) => WindowInputs.EncodeChat(text);

    public void Send(Channel channel, uint? playerId, string? tellName, string text)
    {
        int wire = channel switch
        {
            Channel.Talk => 1, Channel.Shout => 2, Channel.Whisper => 3,
            Channel.Tell => 4, Channel.Party => 6, Channel.DM => 14,
            _ => throw new InvalidOperationException("Unsupported chat channel.")
        };
        if (playerId is uint target)
        {
            // Keep the account seen at submission. The numeric ID may have a
            // different owner when the desktop or server processes this event.
            if (!_players.TryGetValue(target, out var row) || row.Account.Length == 0)
                throw new InvalidOperationException("Missing chat recipient identity.");
            tellName = CX.Framework.Native.EngineText(row.Account);
        }
        ++Sent;
        Events.Enqueue(("send", wire, playerId is uint id ? id : -1L, tellName ?? "", text));
    }

    public void Typing(int eventType, int mode)
    {
        ++FocusEvents;
        Events.Enqueue(("typing", eventType, mode, "", ""));
    }
}