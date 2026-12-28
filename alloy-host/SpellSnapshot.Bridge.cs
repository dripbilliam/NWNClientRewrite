#if NWNANALOG_STANDALONE
using System.Numerics;
using CX.Services.Camera;

namespace CX.Services.Spellbook;

// Physical class, known-list and slot indexes come from the current player.
// An empty memorized slot is a null element at its original index.
internal sealed partial class SpellbookInput
{
    public uint PlayerOid = TargetSnapshot.Invalid;
    public Vector3 PlayerPos { get; set; }
    public string CharacterKey = "";
    public uint HoveredOid = TargetSnapshot.Invalid;
    // Key and target-window events can clear a lock between two input publications.
    // Keep only the scope check here. CX reads the lock when it takes its snapshot.
    internal Func<SpellbookInput, bool>? HasTargetOwner;
    internal uint Lock => StandaloneSpellCatalog.Owner == this && HasTargetOwner?.Invoke(this) == true
        ? TabTargetService.Lock : 0;
    public Func<uint, SpellbookTargetInput?>? Lookup;
    public ushort[] Feats = [], BonusFeats = [];
    public byte[] MetaCosts = [];
    public int NumClasses { get; set; }
    public SpellbookClassInput[] Classes = [];
    public Dictionary<byte, uint[]> Domains = new();

    // Validate the whole disclosure before CX starts reading pooled views.
    internal bool HasPlayerData()
    {
        if (string.IsNullOrWhiteSpace(CharacterKey) || !float.IsFinite(PlayerPos.LengthSquared()) ||
            MetaCosts.Length != MetaMagicDef.Bits.Length || NumClasses is < 1 or > 256 ||
            Classes.Length > byte.MaxValue || Domains.Count > 256 || Lookup == null)
            return false;
        for (int i = 0; i < Domains.Count; i++)
            if (!Domains.TryGetValue((byte)i, out var row) || row.Length != SpellbookSnapshot.MaxLevels)
                return false;
        const int levels = SpellbookSnapshot.MaxLevels;
        foreach (var c in Classes)
        {
            if (c == null) return false;
            if (c.IsSpellCaster == 0) continue;
            if (c.SpellsPerDayLeft.Length != levels || c.MinAbilityMet.Length != levels ||
                c.GainWithBonus.Length != levels || c.SpellLevels.Length != Spells.Length ||
                c.Known.Length != levels || c.Memorized.Length != levels)
                return false;
            for (int lv = 0; lv < levels; ++lv)
                if (c.Known[lv] == null || c.Memorized[lv] == null) return false;
        }
        return true;
    }
}

internal sealed class SpellbookClassInput
{
    public byte ClassId { get; init; } = byte.MaxValue;
    public byte Level { get; init; }
    public byte School { get; init; }
    public byte Domain1 { get; init; } = byte.MaxValue;
    public byte Domain2 { get; init; } = byte.MaxValue;
    public string Name = "";
    public byte IsSpellCaster { get; init; }
    public byte MemorizesSpells { get; init; }
    public byte SpellbookRestricted { get; init; }
    public byte PickDomains { get; init; }
    public byte[] SpellsPerDayLeft = [], GainWithBonus = [], SpellLevels = [];
    public bool[] MinAbilityMet = [];
    public uint[][] Known = [];
    public SpellbookSlotInput?[][] Memorized = [];
}

internal sealed class SpellbookSlotInput
{
    public uint SpellId { get; init; }
    public byte MetaType { get; init; }
    public byte IsDomain { get; init; }
    public byte Readied { get; init; }
}

internal sealed class SpellbookTargetInput
{
    public byte Type { get; init; }
    public byte Attitude { get; init; }
    public Vector3 Position;
    public string OverrideName = "";
}
#endif