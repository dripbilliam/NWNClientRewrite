namespace CX.Alloy.Db;

internal static class InstalledPalettes
{
    internal static void Load()
    {
        long before = PltPalettes.Loads;
        PltPalettes.LoadDefaults();
        TexRegistry.CheckCatalogAccess();
        if (PltPalettes.Loads - before != PltPalettes.Slots)
            throw new InvalidOperationException("CX did not load all seven palette slots.");
        PltPalettes.Create();
        if (PltPalettes.Texture == 0 || PltPalettes.Sent.Length != PltPalettes.Height * PltPalettes.RowBytes)
            throw new InvalidOperationException("CX did not publish the complete palette.");
    }
}
