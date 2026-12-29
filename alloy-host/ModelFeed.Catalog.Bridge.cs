#if NWNANALOG_STANDALONE
using CX.Alloy.Db;

namespace CX.Alloy;

internal static unsafe partial class ModelFeed
{
    // Only TryParseFresh consumes this location, synchronously. Worker tokens
    // and their admission and validity checks remain with the model source.
    private static Token? CompileLocation(SessionCatalog source, string resref, out string? why)
    {
        ushort type = TypeOf(resref, out string name);
        var location = source.FileLocation(name, type);
        why = location.IsNull ? $"Missing {resref} in the session catalog." : null;
        return location.IsNull ? null : new Token { Name = name, Type = type, Loc = location };
    }
}
#endif
