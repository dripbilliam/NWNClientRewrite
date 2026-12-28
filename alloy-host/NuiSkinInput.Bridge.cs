#if NWNANALOG_STANDALONE
using static CX.Alloy.TexLoadRead;

namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    internal static bool LocateNuiSkinResource(string name, ushort type, out TexLocation location, out string? why)
    {
        if (TextureFiles == null)
        {
            location = default;
            why = "no active NUI file catalog";
            return false;
        }
        // SourceOf needs the physical location, not the format race's table kind.
        bool found = TryLocateResource(name, type, out location, out why);
        CheckCatalogAccess();
        if (!found) why ??= "no such resource";
        return found;
    }
}
#endif
