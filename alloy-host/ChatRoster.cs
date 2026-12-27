using CX.Services.Chat.Core;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection : IPlayerResolver
{
    private Dictionary<uint,(string Character,string Account)> _players = new();
    private string[] _online = [];
    private uint? _local;

    internal void SetRoster(uint local, Dictionary<uint,(string Character,string Account)> entries)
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

    // CX resolves character names and account names through distinct lookups.
    public string? PlayerNameOf(uint id) =>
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