#if NWNANALOG_STANDALONE
using System.Text;
using System.Runtime.InteropServices;

namespace CX.Services.Spellbook;

internal sealed partial class SpellbookInput
{
    internal SpellbookSpellInput[] Spells = [];
}

internal sealed class SpellbookSpellInput
{
    public string Name = "", Desc = "", Range = "", Vs = "";
    public byte School, InnateLevel, MetaMagic;
    public ushort TargetType;
    public int HostileSetting, SpontaneouslyCast;
    public uint FeatId;
    public byte[] IconResRef = [];
    public uint MasterSpell = uint.MaxValue;
    public uint[] SubRadialList = [];
}

// One physical table per live rules owner. SpellbookNative owns the cache
// and interprets all IDs, including the unfiltered eight sub-radial cells.
internal static class StandaloneSpellCatalog
{
    private static SpellbookInput? _owner;
    internal static SpellbookInput? Owner => _owner;
    internal static SpellbookSpellInput[]? Current => _owner?.Spells;

    internal static void Bind(SpellbookInput input)
    {
        if (_owner != null || input.Spells.Length == 0)
            throw new InvalidOperationException("Missing or already owned spell catalog.");
        SpellbookNative.ClearCaches();
        _owner = input;
    }

    internal static void Release(SpellbookInput input)
    {
        if (_owner != input) throw new InvalidOperationException("Stale spell catalog release.");
        _owner = null;
        SpellbookNative.ClearCaches();
    }

    // Gameplay prompts can precede the first spell window. The controlled
    // player owns the table from its first complete publication until release.
    internal static void PublishSession(SpellbookInput input, ReadOnlySpan<string> text, ReadOnlySpan<int> fields)
    {
        Publish(input, text, fields);
        if (_owner == null) Bind(input);
    }

    internal static void Publish(SpellbookInput input, ReadOnlySpan<string> text, ReadOnlySpan<int> fields)
    {
        const int width = 16;
        if (_owner != null && _owner != input) throw new InvalidOperationException("Stale spell catalog.");
        if (fields.IsEmpty || fields.Length % width != 0 || text.Length != fields.Length / width * 5)
            throw new InvalidDataException("Incomplete CX spell rules.");
        var rows = new SpellbookSpellInput[fields.Length / width];
        for (int i = 0; i < rows.Length; i++)
        {
            var t = text.Slice(i * 5, 5);
            var f = fields.Slice(i * width, width);
            rows[i] = new()
            {
                Name = t[0], Desc = t[1], Range = t[3], Vs = t[4],
                IconResRef = Encoding.ASCII.GetBytes(t[2][..Math.Min(16, t[2].Length)]),
                School = checked((byte)f[0]), TargetType = checked((ushort)f[1]),
                InnateLevel = checked((byte)f[2]), MetaMagic = checked((byte)f[3]),
                HostileSetting = f[4], SpontaneouslyCast = f[5], MasterSpell = unchecked((uint)f[6]),
                SubRadialList = MemoryMarshal.Cast<int, uint>(f.Slice(7, 8)).ToArray(),
                FeatId = unchecked((uint)f[15])
            };
        }
        // A failed read must leave the last complete publication intact.
        if (_owner == input) SpellbookNative.ClearCaches();
        input.Spells = rows;
    }
}
#endif