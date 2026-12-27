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

#if NWNANALOG_STANDALONE
    internal void Invite(uint partyObject)
    {
        // CX has already selected the party object. Attach only the identity
        // the session needs to verify it, before a roster update can arrive.
        uint? owner = null;
        foreach (var (id, player) in _players)
        {
            if (player.Party != partyObject) continue;
            if (owner != null || partyObject == 0x7f000000 || player.Account.Length == 0)
                throw new InvalidDataException("Unconfirmed party invitation owner.");
            owner = id;
        }
        if (owner is not uint target) throw new InvalidDataException("Retired party invitation target.");
        Events.Enqueue(("invite", unchecked((int)target), partyObject,
            CX.Framework.Native.EngineText(_players[target].Account), ""));
    }
#endif

    public void Typing(int eventType, int mode)
    {
        ++FocusEvents;
        Events.Enqueue(("typing", eventType, mode, "", ""));
    }
}