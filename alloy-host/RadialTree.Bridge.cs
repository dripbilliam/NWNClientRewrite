#if NWNANALOG_STANDALONE
namespace CX.Services.Radial;

// CX's own slot table, with real callbacks in place of an original-game
// menu object. A creator owns its child until the whole source retires.
internal readonly record struct RadialMenuRef(nint Engine, RadialMenuSource? Source)
{
    public static implicit operator RadialMenuRef(nint pointer) => new(pointer, null);
    internal bool IsNull => Engine == 0 && Source == null;
}

internal sealed class RadialMenuSource : IDisposable
{
    private readonly RadialAction?[] _entries = new RadialAction?[RadialTree.SlotCount];
    private readonly RadialMenuSource?[] _children = new RadialMenuSource?[RadialTree.SlotCount];
    private bool _closed;

    private MenuTradeInput? _trade;
    internal MenuTradeInput? Trade
    {
        get { ObjectDisposedException.ThrowIf(_closed, this); return _trade; }
    }

    internal RadialMenuSource(RadialAction[] entries, MenuTradeInput? trade = null)
    {
        ArgumentNullException.ThrowIfNull(entries);
        _trade = trade;
        foreach (var entry in entries)
        {
            if (entry == null || (uint)entry.Index >= RadialTree.SlotCount || _entries[entry.Index] != null ||
                entry.Row.Label == null || entry.Row.Icon == null || entry.Row.Count == null ||
                entry.Handler == null || entry.Row.Kind != (entry.Children != null ? SlotKind.Creator : SlotKind.Entry) ||
                (entry.Activate == null && entry.Children == null && !entry.Row.Disabled) ||
                (entry.Activate != null && string.IsNullOrWhiteSpace(entry.Handler)) ||
                entry.Row.Obj != 0 || entry.Row.Fn != 0 || entry.Row.Adj != 0 || entry.Row.Child != 0)
                throw new ArgumentException("Invalid or duplicate menu slot.", nameof(entries));
            _entries[entry.Index] = entry;
        }
    }

    internal RadialMenuRef Menu => new(0, this);

    internal RadialAction? Entry(int index)
    {
        ObjectDisposedException.ThrowIf(_closed, this);
        return (uint)index < _entries.Length ? _entries[index] : null;
    }

    internal RadialMenuRef Child(int index)
    {
        if (Entry(index)?.Children is not { } read) return default;
        if (_children[index] == null)
        {
            var actions = read();
            ObjectDisposedException.ThrowIf(_closed, this);
            _children[index] = new RadialMenuSource(actions);
        }
        return _children[index]!.Menu;
    }

    public void Dispose()
    {
        if (_closed) return;
        _closed = true;
        _trade = null;
        foreach (var child in _children) child?.Dispose();
        Array.Clear(_children);
        Array.Clear(_entries);
    }
}

internal static unsafe partial class RadialTree
{
    internal static RadialSlot ReadSlot(RadialMenuRef menu, int i)
    {
        if (menu.Source == null) return ReadSlot(menu.Engine, i);
        if (menu.Source.Entry(i) is not { } entry) return default;
        return entry.Row with { EntryName = entry.Activate == null ? "" : entry.Handler };
    }

    internal static RadialMenuRef Materialize(RadialMenuRef menu, int i) =>
        menu.Source is { } source ? source.Child(i) : Materialize(menu.Engine, i);

    internal static bool Invoke(RadialMenuRef menu, int i)
    {
        if (menu.Source == null) return Invoke(menu.Engine, i);
        if (menu.Source.Entry(i) is not { Row.Disabled: false, Activate: { } activate }) return false;
        activate();
        return true;
    }
}
#endif