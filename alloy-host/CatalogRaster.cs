using CX.Alloy.Db;

namespace CX.Alloy;

internal static unsafe partial class TexLoad
{
    // Only the table lookup belongs to the client. The format list, priority
    // and tie breaking are the same ones used by Alloy's Winner.
    internal static ushort CatalogRaster(IResourceSource source, string name)
    {
        var types = FormatOrder;
        Span<int> kinds = stackalloc int[types.Length];
        for (int i = 0; i < types.Length; i++)
        {
            int kind = source.StorageKind(name, types[i]);
            if (kind != 0 && KindRank(kind) == int.MaxValue)
                throw new InvalidDataException($"Unknown catalog kind {kind} for {name}:{types[i]}.");
            kinds[i] = kind;
        }
        int winner = Pick(kinds);
        return winner < 0 ? (ushort)0 : types[winner];
    }
}
