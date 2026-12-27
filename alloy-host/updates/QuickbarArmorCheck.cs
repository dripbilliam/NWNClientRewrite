using CX.Alloy.Db;

namespace CX.Services.Radial;

// Inspect CX's existing cache after presentation. Calling Pair here would
// load a missing input and could hide a skipped draw.
internal static partial class RadialIconsPlt
{
    internal static int HeldCount => _byResref.Count;
    internal static TexState HeldState(string name) =>
        _byResref.TryGetValue(name, out var id) ? TexRegistry.StateOf(id) : TexState.Free;
    internal static uint HeldTexture(string name) =>
        _byResref.TryGetValue(name, out var id) && TexRegistry.TryResident(id, out uint tex, out _) ? tex : 0;
}