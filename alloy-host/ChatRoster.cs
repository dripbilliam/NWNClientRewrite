using System.Runtime.InteropServices;
using CX.Services.Chat.Core;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection : IPlayerResolver
{
    internal readonly record struct RosterPlayer(string Character, string Account,
        uint Creature = 0x7f000000, uint Party = 0x7f000000);
    private Dictionary<uint,RosterPlayer> _players = new();
    private string[] _online = [];
    private uint? _local;

    internal void ReadRoster(uint local, uint* players, byte** characters, byte** accounts,
        uint* creatures, uint* party, int count)
    {
        if (count < 0 || count > 0 && (players == null || characters == null || accounts == null ||
            creatures == null || party == null)) throw new InvalidDataException("Invalid chat roster.");
        var entries = new Dictionary<uint,RosterPlayer>(count);
        for (int i = 0; i < count; ++i)
        {
            if (characters[i] == null || accounts[i] == null || players[i] >= 0xfffffffe)
                throw new InvalidDataException("Invalid chat player.");
            var character = ByteText(Marshal.PtrToStringUTF8((nint)characters[i])!);
            var account = ByteText(Marshal.PtrToStringUTF8((nint)accounts[i])!);
            if (!entries.TryAdd(players[i], new(character, account, creatures[i], party[i])))
                throw new InvalidDataException("Duplicate chat player.");
        }
        SetRoster(local, entries);
    }

    internal void SetRoster(uint local, Dictionary<uint,RosterPlayer> entries)
    {
        _players = entries;
        _local = entries.ContainsKey(local) ? local : null;
        _online = entries.Values.Select(row => row.Character).Where(s => s.Length > 0).ToArray();
    }

    public uint? LocalIngestId() => _local;
    public IReadOnlyList<string> OnlineNames() => _online;
    public string? NameOf(uint id) => _players.TryGetValue(id, out var row) && row.Character.Length > 0 ? row.Character : null;
    internal uint? AccountId(string account)
    {
        if (account.Length == 0) return null;
        foreach (var p in _players) if (p.Value.Account == account) return p.Key;
        return null;
    }

    public uint? Resolve(string name)
    {
        if (name.Length == 0) return null;
#if NWNANALOG_STANDALONE
        foreach (var p in _players)
            if (p.Key != uint.MaxValue && CX.Framework.Native.EngineText(p.Value.Character) == name) return p.Key;
        return null;
    }

    public uint? PlayerOfCreature(uint creatureId)
    {
        if (creatureId == 0 || creatureId == 0x7f000000) return null;
        foreach (var p in _players) if (p.Value.Creature == creatureId) return p.Key;
        return null;
    }

    public uint? CreatureOf(uint playerId) =>
        _players.TryGetValue(playerId, out var row) ? row.Creature : null;

    public uint? PartyObjectOf(string characterName) =>
        Resolve(characterName) is uint id ? _players[id].Party : null;

    // CX copies the account into its history during synchronous ingestion.
    // Only that read belongs to the speech receipt. A later click uses the live roster.
    private (uint Player, string Account)? _speaker;

    internal void ReceiveSpeech(ReadOnlySpan<byte> raw, uint mask, int minor, uint player,
        ReadOnlySpan<byte> portrait, string account)
    {
        if (_speaker.HasValue) throw new InvalidOperationException("Nested chat delivery.");
        if (account.Length != 0)
        {
            if (player >= 0xfffffffe) throw new InvalidDataException("Speaker has no player ID.");
            _speaker = (player, ByteText(account));
        }
        try { CX.Services.Chat.ChatService.AppendStandalone(this, raw, mask, minor, player, portrait); }
        finally { _speaker = null; }
    }

    // CX resolves character names and account names through distinct lookups.
    public string? PlayerNameOf(uint id) =>
        _speaker is { } speaker && speaker.Player == id ? speaker.Account :
        _players.TryGetValue(id, out var row) && row.Account.Length > 0 ? row.Account : null;

    public uint? ResolvePlayer(string name)
    {
        if (name.Length == 0) return null;
        // Pinned tabs use the original byte string. Typed /tp names come from the editor.
        foreach (var p in _players)
            if (p.Key != uint.MaxValue && (p.Value.Account == name || CX.Framework.Native.EngineText(p.Value.Account) == name))
                return p.Key;
#else
        foreach (var p in _players) if (string.Equals(p.Value.Character, name, StringComparison.OrdinalIgnoreCase)) return p.Key;
        foreach (var p in _players) if (string.Equals(p.Value.Account, name, StringComparison.OrdinalIgnoreCase)) return p.Key;
#endif
        return null;
    }
}