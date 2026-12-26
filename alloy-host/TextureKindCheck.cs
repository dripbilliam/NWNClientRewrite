namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    // An object can share a model's Auto slot while its first offer is waiting.
    // These are assertions on generation-checked IDs, never owning references.
    private static readonly Dictionary<TexId, TexKind> _checkKind = new();

    internal static void ExpectKind(TexId id, TexKind expected)
    {
        if (!Valid(id) || expected == TexKind.Auto)
            throw new InvalidDataException("Expected a live texture and a specific material type.");
        TexKind actual = KindOf(id);
        if (actual == expected) return;
        if (actual != TexKind.Auto || (!_checkKind.TryAdd(id, expected) && _checkKind[id] != expected))
            throw new InvalidDataException($"Unexpected texture kind for {ResrefOf(id)}. Expected {expected}.");
    }
}