namespace CX.Alloy.Db;

internal static class InstalledPalettes
{
    internal static void Load()
    {
        long before = PltPalettes.Loads;
        PltPalettes.LoadDefaults();
        if (PltPalettes.Loads - before != PltPalettes.Slots)
            throw new InvalidOperationException("CX did not load all seven palette slots.");
        PltPalettes.Create();
        if (!PltPalettes.Ready || PltPalettes.Sent.Length != PltPalettes.Height * PltPalettes.RowBytes)
            throw new InvalidOperationException("CX did not publish the complete palette.");
    }

    internal static void Apply(DbId obj, ReadOnlySpan<int> colours, bool armour)
    {
        if (colours.Length != PltColors.Layers || !SceneDb.Objects.Valid(obj))
            throw new InvalidDataException("An active object and ten PLT colours are required.");
        ReadOnlySpan<int> banks = [0, 1, 2, 3, 4, 4, 5, 5, 6, 6];
        Span<int> rows = stackalloc int[PltColors.Layers];
        for (int i = 0; i < rows.Length; ++i)
        {
            int slot = armour && i == 3 ? 2 : banks[i];
            rows[i] = slot * PltPalettes.RowsPerSlot + Math.Clamp(colours[i], 0, PltPalettes.SlotHeights[slot] - 1);
        }
        PltColors.SetRows(obj, rows);
    }
}
