using System.Runtime.InteropServices;
using System.Text;
using CX.Services.Quickbar;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Installed blueprints have no server object ID. Exercise the two stock
    // lookups against their real property and the active bar's rule tables
    // without creating an object or changing a live button or its icon cache.
    [UnmanagedCallersOnly]
    public static int CheckCxBarSpell(int generation, long owner, long view, int baseItem,
        int property, int subType, int param, byte* expected)
    {
        try
        {
            var bar = ActiveBar(generation, owner, view).Spells;
            if (bar.SpellAt(0) == null) throw new InvalidOperationException("Missing active spell rows.");
            var item = new QuickbarItem(baseItem, [new QuickbarProperty(checked((ushort)property), checked((ushort)subType))]);
            var actual = QuickbarNative.TryReadCastSpellProp(default, param, out ushort type, out byte child, item)
                ? Encoding.UTF8.GetString(QuickbarNative.SpellIconResRef(default, bar.SpellIndex(type), child, bar))
                : "";
            if (!string.Equals(actual, Text(expected), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Installed CX spell icon '{actual}', expected '{Text(expected)}'.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxBarSpellTables(int generation, long owner, long view, int* indices, int indexCount,
        byte** icons, int count, int* offsets, int offsetCount, int* children, int childCount)
    {
        try
        {
            var area = QuickbarOwner(generation, owner);
            var bar = area.CustomBar == null
                ? QuickbarArea(generation, owner, view).StockIcons.Spells
                : ActiveBar(generation, owner, view).Spells;
            if (indexCount <= 0 || indices == null || icons == null || count <= 0 || offsets == null ||
                childCount < 0 || childCount != 0 && children == null || count != offsetCount - 1 ||
                offsets[0] != 0 || offsets[count] != childCount)
                throw new InvalidDataException("Incomplete standalone spell table columns.");
            var rows = new QuickbarSpell[count];
            ReadOnlySpan<uint> ids = new((uint*)children, childCount);
            for (int i = 0; i < count; i++)
            {
                if (offsets[i] < 0 || offsets[i + 1] < offsets[i] || offsets[i + 1] > childCount)
                    throw new InvalidDataException("Invalid sub-spell span at row " + i);
                rows[i] = new QuickbarSpell(Encoding.UTF8.GetBytes(Text(icons[i])), ids[offsets[i]..offsets[i + 1]].ToArray());
            }
            bar.SetSpellRows(new ReadOnlySpan<int>(indices, indexCount), rows);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
