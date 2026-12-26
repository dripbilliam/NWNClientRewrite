using CX.Services.Radial;

namespace NWNAnalog.AlloyHost;

// One CX item catalog for the controlled player. Neither window owns the
// other's icon references. CX holds the actual layers, including replacements.
internal sealed partial class PlayerItemIcons : IDisposable
{
    private readonly HashSet<uint> _items = new();
    private readonly HashSet<PlayerItemIcons> _owners;
    internal PlayerItemIcons(HashSet<PlayerItemIcons> owners)
    {
        _owners = owners;
        if (owners.Count == 0) ItemArtwork.BeginStandalone();
        owners.Add(this);
    }

    internal void Set(uint item, IconKind kind, int width, int height, bool rotate,
                      ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        ObjectDisposedException.ThrowIf(!_owners.Contains(this), this);
        ItemArtwork.SetStandaloneItem(item, kind, width, height, rotate, names, rows);
        _items.Add(item);
    }

    internal void Remove(uint item)
    {
        if (_items.Remove(item) && !_owners.Any(owner => owner._items.Contains(item)))
            ItemArtwork.RemoveStandaloneItem(item);
    }

    public void Dispose()
    {
        if (!_owners.Remove(this)) return;
        if (_owners.Count == 0) ItemArtwork.EndStandalone();
        else foreach (uint item in _items)
            if (!_owners.Any(owner => owner._items.Contains(item))) ItemArtwork.RemoveStandaloneItem(item);
        _items.Clear();
    }
}