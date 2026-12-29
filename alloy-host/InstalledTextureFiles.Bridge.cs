#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using CX.Alloy.Db;
using CX.MdlCheck;
using static CX.Alloy.TexLoadRead;

namespace NWNAnalog.AlloyHost;

// Only the installed CLI scene has a single KEY instead of the live catalog.
// Keep CX's archive reader as the sole owner of the index and the BIF tables.
internal sealed partial class InstalledScene : TexRegistry.ITextureFiles
{
    [UnsafeAccessor(UnsafeAccessorKind.Field, Name = "_byName")]
    private static extern ref readonly Dictionary<(string, ushort), KeyBif.Entry> Entries(KeyBif archive);

    [UnsafeAccessor(UnsafeAccessorKind.Field, Name = "_bifNames")]
    private static extern ref readonly string[] Paths(KeyBif archive);

    [UnsafeAccessor(UnsafeAccessorKind.Method, Name = "Table")]
    private static extern (long Offset, int Size)[] Table(KeyBif archive, int bif);

    int TexRegistry.ITextureFiles.StorageKind(string name, ushort type) =>
        TexRegistry.CatalogAccessible ? ((IResourceSource)this).StorageKind(name, type) : 0;

    TexLocation TexRegistry.ITextureFiles.LocateTexture(string name, ushort type)
    {
        if (!TexRegistry.CatalogAccessible) return default;
        try
        {
            if (!Entries(Resources).TryGetValue((name.ToLowerInvariant(), type), out var entry))
                return default;
            // Entry.Offset is the slot within this BIF, not a byte offset.
            var table = Table(Resources, entry.Bif);
            if ((ulong)entry.Offset >= (ulong)table.Length) return default;
            var row = table[entry.Offset];
            return new TexLocation(KindBif, 0, Paths(Resources)[entry.Bif], row.Offset,
                row.Size, row.Size, false, type);
        }
        catch (Exception error)
        {
            TexRegistry.CatalogFailed(error);
            return default;
        }
    }
}
#endif
