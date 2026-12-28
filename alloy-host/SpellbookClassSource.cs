using CX.Services.Spellbook;

namespace NWNAnalog.AlloyHost;

// One received class at its original multi-class index. CX traverses the
// disclosed levels, known IDs and physical slots when it fills its snapshot.
internal static class SpellbookClassSource
{
    internal static SpellbookClassInput Read(int spellRows, string name,
        ReadOnlySpan<int> fields, ReadOnlySpan<int> spells, ReadOnlySpan<int> levels,
        ReadOnlySpan<int> known, ReadOnlySpan<int> slots)
    {
#if NWNANALOG_STANDALONE
        const int classFields = 9;
        int width = fields.Length == classFields && fields[5] != 0 ? 3 : 2;
#else
        const int width = 2, classFields = 10;
#endif
        if (fields.Length != classFields || levels.Length != width * 10 ||
            fields[5] != 0 && spells.Length != spellRows || known.Length % 2 != 0 || slots.Length % 6 != 0)
            throw new InvalidDataException("Incomplete spell class.");
        var row = new SpellbookClassInput
        {
            ClassId = checked((byte)fields[0]), Level = checked((byte)fields[1]), Name = name,
            School = checked((byte)fields[2]), Domain1 = checked((byte)fields[3]), Domain2 = checked((byte)fields[4]),
#if NWNANALOG_STANDALONE
            IsSpellCaster = checked((byte)fields[5]), MemorizesSpells = checked((byte)fields[6]),
            SpellbookRestricted = checked((byte)fields[7]), PickDomains = checked((byte)fields[8]),
            GainWithBonus = width == 3 ? new byte[10] : [],
#else
            IsSpellCaster = fields[5] != 0, MemorizesSpells = fields[6] != 0,
            SpellbookRestricted = fields[7] != 0, PickDomains = fields[8] != 0, MinCastingLevel = fields[9],
#endif
            SpellLevels = new byte[spells.Length], SpellsPerDayLeft = new byte[10], MinAbilityMet = new bool[10],
            Known = new uint[10][], Memorized = new SpellbookSlotInput?[10][]
        };
        for (int i = 0; i < spells.Length; i++) row.SpellLevels[i] = checked((byte)spells[i]);
        var ids = new List<uint>[10];
        var memory = new List<SpellbookSlotInput?>[10];
        for (int i = 0; i < 10; i++)
        {
            row.SpellsPerDayLeft[i] = checked((byte)levels[width*i]);
            row.MinAbilityMet[i] = levels[width*i+1] != 0;
#if NWNANALOG_STANDALONE
            if (width == 3) row.GainWithBonus[i] = checked((byte)levels[width*i+2]);
#endif
            ids[i] = [];
            memory[i] = [];
        }
        for (int k = 0; k < known.Length; k += 2)
        {
            if ((uint)known[k] >= ids.Length) throw new InvalidDataException("Invalid known spell level.");
            ids[known[k]].Add(checked((uint)known[k+1]));
        }
        for (int k = 0; k < slots.Length; k += 6)
        {
            if ((uint)slots[k] >= memory.Length) throw new InvalidDataException("Invalid prepared spell level.");
            var list = memory[slots[k]];
            if (slots[k+1] != list.Count) throw new InvalidDataException("Out-of-order spell slots.");
            list.Add(slots[k+2] == -1 ? null : new SpellbookSlotInput
            {
                SpellId = checked((uint)slots[k+2]), MetaType = checked((byte)slots[k+3]),
#if NWNANALOG_STANDALONE
                IsDomain = checked((byte)slots[k+4]), Readied = checked((byte)slots[k+5])
#else
                IsDomain = slots[k+4] != 0, Readied = slots[k+5] != 0
#endif
            });
        }
        for (int i = 0; i < 10; i++)
        {
            row.Known[i] = ids[i].ToArray();
            row.Memorized[i] = memory[i].ToArray();
        }
        return row;
    }
}
