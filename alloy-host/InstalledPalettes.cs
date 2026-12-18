using System.Runtime.CompilerServices;
using CX.MdlCheck;

namespace CX.Alloy.Db;

// The stock SetPalette entry point opens CExoResMan inside nwmain. This client
// owns the KEY/BIFs. Populate the same palette slots from those bytes at boot,
// with Alloy's own TGA decoder, vertical flip, alpha grading and GPU upload.
// PltPalettes is sealed to a single source file in the pinned CX revision.
// .NET 10's typed accessors keep that file and its rendering code untouched.
internal static class InstalledPalettes
{
    private const string Palette = "CX.Alloy.Db.PltPalettes, NWNAnalog.AlloyHost";
    private static readonly int[] Heights = new int[PltPalettes.Slots];

    [UnsafeAccessor(UnsafeAccessorKind.StaticMethod, Name = "Decode")]
    private static extern bool Decode([UnsafeAccessorType(Palette)] object? type, ReadOnlySpan<byte> raw,
        out string? why, out byte[]? rgba, out int width, out int height);
    [UnsafeAccessor(UnsafeAccessorKind.StaticMethod, Name = "MarkGraded")]
    private static extern void MarkGraded([UnsafeAccessorType(Palette)] object? type, int slot);
    [UnsafeAccessor(UnsafeAccessorKind.StaticField, Name = "_master")]
    private static extern ref byte[] Master([UnsafeAccessorType(Palette)] object? type);
    [UnsafeAccessor(UnsafeAccessorKind.StaticField, Name = "_set")]
    private static extern ref bool[] Populated([UnsafeAccessorType(Palette)] object? type);
    [UnsafeAccessor(UnsafeAccessorKind.StaticField, Name = "_loaded")]
    private static extern ref int Loaded([UnsafeAccessorType(Palette)] object? type);
    [UnsafeAccessor(UnsafeAccessorKind.StaticField, Name = "_loads")]
    private static extern ref long Loads([UnsafeAccessorType(Palette)] object? type);
    [UnsafeAccessor(UnsafeAccessorKind.StaticField, Name = "_dirty")]
    private static extern ref bool Dirty([UnsafeAccessorType(Palette)] object? type);

    internal static void Load(KeyBif resources)
    {
        if (Master(null).Length != PltPalettes.Height * PltPalettes.RowBytes)
            throw new InvalidOperationException("Attach the Alloy texture registry before reading palettes.");
        var master = new byte[Master(null).Length];
        for (int slot = 0; slot < PltPalettes.Slots; ++slot)
        {
            string name = PltPalettes.Default[slot];
            byte[] bytes = resources.Read(name, 3) ?? throw new FileNotFoundException($"Missing {name}.tga.");
            if (!Decode(null, bytes, out string? why, out byte[]? rgba, out int w, out int h) ||
                rgba == null || w != PltPalettes.Width || h <= 0 || h > PltPalettes.RowsPerSlot)
                throw new InvalidDataException($"Invalid {name}.tga ({w}x{h}). {why}");
            PltPalettes.Compose(master, slot, rgba, w, h);
            Heights[slot] = h;
        }

        // Publish only after all slots were read successfully.
        Master(null) = master;
        for (int slot = 0; slot < PltPalettes.Slots; ++slot)
        {
            MarkGraded(null, slot);
            if (!Populated(null)[slot]) Loaded(null)++;
            Populated(null)[slot] = true;
            Loads(null)++;
        }
        Dirty(null) = true;
        PltPalettes.Create();
        if (!PltPalettes.Ready || !PltPalettes.Sent.SequenceEqual(master))
            throw new InvalidOperationException("Alloy did not publish the complete installed palette.");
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
            rows[i] = slot * PltPalettes.RowsPerSlot + Math.Clamp(colours[i], 0, Heights[slot] - 1);
        }
        PltColors.SetRows(obj, rows);
    }
}
