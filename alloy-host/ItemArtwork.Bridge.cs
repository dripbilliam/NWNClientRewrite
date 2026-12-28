#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Services.Nui;

namespace CX.Services.Radial;

// The live area supplies item data once for inventory, equipment and shortcuts.
// Disclosure is checked separately by CX for every server window request.
internal static class ItemArtwork
{
    internal sealed record ItemIconSource(IconKind Kind, int Width, int Height, bool CanRotate,
        string[] Names, TexId[] Layers, int[] Rows) : NuiItemIcons.IconSource(Kind, Width, Height, Names, Rows)
    {
        internal void Release()
        {
            foreach (TexId layer in Layers) if (!layer.IsNull) TexRegistry.Release(layer);
        }
    }

    private static TexRegistry.ITextureFiles? _owner;
    private static readonly Dictionary<uint, ItemIconSource> _items = new();
    internal static bool Standalone => _owner != null && ReferenceEquals(_owner, TexRegistry.TextureFiles);
    private static Dictionary<uint, ItemIconSource> Items => Standalone ? _items :
        throw new InvalidOperationException("No active item catalog.");

    internal static void BeginStandalone()
    {
        if (_owner != null || TexRegistry.CatalogReader == null || TexRegistry.TextureFiles == null)
            throw new InvalidOperationException("Missing or duplicate area item catalog.");
        IconFrames.ReleaseCatalog();
        _owner = TexRegistry.TextureFiles;
    }

    internal static void EndStandalone()
    {
        if (_owner == null) return;
        foreach (var source in Items.Values) source.Release();
        _items.Clear();
        RadialIconsPlt.ReleaseCatalog();
        IconFrames.ReleaseCatalog();
        _owner = null;
    }

    internal static TexId AcquireIcon(string name, TexKind kind)
    {
        var id = TexRegistry.Acquire(name, kind);
        if (!TexRegistry.Final(id)) return id;
        if (!id.IsNull) TexRegistry.Release(id);
        throw new InvalidOperationException($"Missing {kind} icon {name}.");
    }

    internal static void SetStandaloneItem(uint item, IconKind kind, int cellsW, int cellsH, bool canRotate,
                                           ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        var items = Items;
        if (item == 0 || item == Inventory.InventoryModel.Invalid || cellsW <= 0 || cellsH <= 0)
            throw new ArgumentException("Invalid icon owner or cell dimensions.");
        var source = AcquireStandaloneSource(kind, cellsW, cellsH, canRotate, names, rows);
        items.TryGetValue(item, out var old);
        try { items[item] = source; }
        catch { source.Release(); throw; }
        old?.Release();
    }

    internal static ItemIconSource HoldCardLook(NuiItemIcons.IconSource source)
    {
        if (!Standalone || source.Width <= 0 || source.Height <= 0)
            throw new InvalidOperationException("Invalid area or appearance dimensions.");
        return AcquireStandaloneSource(source.Kind, source.Width, source.Height, false, source.Names, source.Rows);
    }

    private static ItemIconSource AcquireStandaloneSource(IconKind kind, int cellsW, int cellsH, bool canRotate,
                                                          ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        bool plt = ValidateSource(kind, names, rows);
        // Armor is a list of candidates. CX resolves PLTs on demand and
        // retains the pairs in RadialIconsPlt for the content lifetime.
        var source = new ItemIconSource(kind, cellsW, cellsH, canRotate, names.ToArray(),
            kind == IconKind.Armor ? [] : new TexId[names.Length], rows.ToArray());
        try
        {
            for (int i = 0; i < source.Layers.Length; i++)
                source.Layers[i] = AcquireIcon(names[i], plt ? TexKind.Plt : TexKind.Plain);
            TexRegistry.CheckCatalogAccess();
            return source;
        }
        catch
        {
            source.Release();
            throw;
        }
    }

    internal static bool ValidateSource(IconKind kind, ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        bool countOk = kind switch
        {
            IconKind.Plain or IconKind.Layered => names.Length == 1,
            IconKind.Composite => names.Length == 3,
            IconKind.Armor => names.Length is >= 1 and <= RadialIcons.MaxLayers,
            _ => false,
        };
        bool plt = kind is IconKind.Layered or IconKind.Armor;
        if (!countOk || rows.Length != (plt ? RadialIcons.PltRows * names.Length : 0))
            throw new ArgumentException($"Invalid {kind} icon layers or palette count.");
        foreach (int row in rows)
            if ((uint)row >= PltPalettes.Height) throw new ArgumentOutOfRangeException(nameof(rows));
        return plt;
    }

    internal static void RemoveStandaloneItem(uint item)
    {
        if (Items.Remove(item, out var old)) old.Release();
    }

    internal static ItemIconSource? FindStandaloneItem(uint item) => Items.GetValueOrDefault(item);

    // CX passes the item's object ID as its icon handle. Missing or withdrawn
    // records have no texture. The original game's icon pointer is never used.
    // Only a card's synchronous read of a CX item handle needs this admission.
    // An inventory or quickbar can still have a hold after disclosure ends.
    private static Func<uint, bool>? _cardItem;

    internal static void WithCardItems(Func<uint, bool> item, Action draw)
    {
        if (_cardItem != null) throw new InvalidOperationException("Nested card artwork read.");
        _cardItem = item;
        try { draw(); }
        finally { _cardItem = null; }
    }

    internal static ItemIconSource? ForHandle(nint handle)
    {
        if (!Standalone || (nuint)handle > uint.MaxValue) return null;
        uint id = (uint)handle;
        if (_cardItem != null && !_cardItem(id)) return null;
        return FindStandaloneItem(id);
    }

    // Supply the same held plain or PLT textures and compacted palette rows
    // the player published. CX consumes this scratch in the same draw call.
    internal static int ReadLayers(ItemIconSource source, Span<int> textures, Span<bool> plt, Span<int> rows)
    {
        if (source.Kind == IconKind.Armor) return RadialIcons.Layers(IntPtr.Zero, textures, source);
        plt.Clear();
        source.Rows.AsSpan().CopyTo(rows);
        for (int i = 0; i < source.Layers.Length; ++i)
        {
            var layer = source.Layers[i];
            plt[i] = TexRegistry.KindOf(layer) == TexKind.Plt;
            textures[i] = TexRegistry.TryResident(layer, out uint name, out _) ? (int)name : 0;
        }
        return source.Layers.Length;
    }

    internal static bool StandaloneItemCells(uint item, out int cellsW, out int cellsH)
    {
        if (Items.TryGetValue(item, out var source))
        {
            cellsW = source.Width;
            cellsH = source.Height;
            return true;
        }
        cellsW = cellsH = 0;
        return false;
    }
}

internal static partial class RadialIconsPlt
{
    internal static void ReleaseCatalog() => Forget();
}

internal static partial class IconFrames
{
    // A new area's resources may replace an identically named sheet in this session.
    internal static void ReleaseCatalog() => _s.ByName.Clear();
}
#else
global using ItemArtwork = CX.Services.Radial.RadialIcons;
#endif