using CX.Services.Quickbar;

namespace NWNAnalog.AlloyHost;

internal sealed class QuickbarSpellRows : IQuickbarSpellSource
{
    // These are the session's indexed rule rows and the active property list in
    // server order. Only CX resolves a quick button's property and sub-spell.
    private int[] _indices = [];
    private QuickbarSpell[] _spells = [];
    private readonly Dictionary<uint, QuickbarItem> _items = new();

    internal int SpellCount => _spells.Length;
    internal int ItemCount => _items.Count;
    internal void RemoveItem(uint item) => _items.Remove(item);

    internal void SetSpellRows(ReadOnlySpan<int> indices, QuickbarSpell[] rows)
    {
        _indices = indices.ToArray();
        _spells = rows;
    }

    internal void ReleaseSpellRows()
    {
        _indices = [];
        _spells = [];
        _items.Clear();
    }

    internal void SetProperties(uint item, int baseItem, ReadOnlySpan<int> types, ReadOnlySpan<int> subTypes)
    {
        if (baseItem < 0 || types.Length != subTypes.Length) throw new InvalidDataException("Invalid item property inputs.");
        var values = new QuickbarProperty[types.Length];
        for (int i = 0; i < values.Length; ++i)
            values[i] = new QuickbarProperty(checked((ushort)types[i]), checked((ushort)subTypes[i]));
        _items[item] = new QuickbarItem(baseItem, values);
    }

    public QuickbarItem? Item(uint oid) => _items.GetValueOrDefault(oid);
    public int SpellIndex(ushort subType) => subType < _indices.Length ? _indices[subType] : -1;
    public QuickbarSpell? SpellAt(int spellId) => (uint)spellId < _spells.Length ? _spells[spellId] : null;
}