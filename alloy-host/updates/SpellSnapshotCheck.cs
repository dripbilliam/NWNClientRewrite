using System.Text.Json;
using CX.Services.Spellbook;

namespace NWNAnalog.Upgrade;

// Uses the installed Chapter 1 player on a private server session. No
// synthetic game pointers, hand-filled class views or action callbacks.
internal static class SpellSnapshotCheck
{
    private static readonly JsonSerializerOptions Json = new() { IncludeFields = true, PropertyNameCaseInsensitive = true };

    internal static SpellbookInput Wizard(out uint doorId, out (byte, byte, uint) withdrawn)
    {
        string file = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")
            ?? throw new InvalidDataException("Missing installed Wizard.");
        using var data = JsonDocument.Parse(File.ReadAllBytes(file));
        var record = data.RootElement.EnumerateArray().Single(x => x.TryGetProperty("withdrawn", out _));
        var change = record.GetProperty("withdrawn");
        withdrawn = (change.GetProperty("lv").GetByte(), change.GetProperty("slot").GetByte(), change.GetProperty("spell").GetUInt32());
        return Installed(record, out doorId);
    }

    internal static SpellbookInput Multiclass()
    {
        string file = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")
            ?? throw new InvalidDataException("Missing installed player data.");
        using var data = JsonDocument.Parse(File.ReadAllBytes(file));
        return Installed(data.RootElement.EnumerateArray().Single(x =>
            x.GetProperty("facts").GetProperty("classes").GetArrayLength() > 1), out _);
    }

    private static SpellbookInput Installed(JsonElement record, out uint doorId)
    {
        var input = record.GetProperty("facts").Deserialize<SpellbookInput>(Json)!;
        var self = new SpellbookTargetInput { Type = 5, OverrideName = record.GetProperty("name").GetString()!, Position = input.PlayerPos };
        uint idDoor = record.GetProperty("doorId").GetUInt32();
        doorId = idDoor;
        var door = record.GetProperty("door").Deserialize<SpellbookTargetInput>(Json)!;
        input.Lookup = id => id == input.PlayerOid ? self : id == idDoor ? door : null;
        var (labels, fields) = SpellCatalogCheck.Read();
        StandaloneSpellCatalog.Publish(input, labels, fields);
        return input;
    }

    internal static void Run(bool reentry, string[] labels, int[] fields)
    {
        string file = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")
            ?? throw new InvalidDataException("Missing installed player data.");
        using var data = JsonDocument.Parse(File.ReadAllBytes(file));
        var snap = new SpellbookSnapshot();
        int players = 0, slots = 0, known = 0, domains = 0, spontaneous = 0;
        bool withdrew = false, multiclass = false;
        foreach (var player in data.RootElement.EnumerateArray())
        {
            var input = player.GetProperty("facts").Deserialize<SpellbookInput>(Json)!;
            var self = new SpellbookTargetInput { Type = 5, OverrideName = player.GetProperty("name").GetString()!, Position = input.PlayerPos };
            uint doorId = player.GetProperty("doorId").GetUInt32();
            var door = player.GetProperty("door").Deserialize<SpellbookTargetInput>(Json)!;
            bool present = true;
            input.Lookup = id => id == input.PlayerOid ? self : id == doorId && present ? door : null;
            StandaloneSpellCatalog.Publish(input, labels, fields);
            StandaloneSpellCatalog.Bind(input);
            try
            {
                if (!SpellbookNative.FillSnapshot(snap) || snap.PlayerOid != input.PlayerOid ||
                    snap.PlayerPos != input.PlayerPos || snap.CharacterKey != input.CharacterKey ||
                    snap.Classes.Count != 1 || snap.ReadySpells.Count == 0 || snap.Target.Oid != TargetSnapshot.Invalid)
                    throw new InvalidDataException($"Missing CX player {input.CharacterKey}.");
                var cv = snap.Classes.Single();
                var cls = input.Classes[cv.MultiClassIdx];
                if (cv.ClassName != cls.Name || cv.ClassId != cls.ClassId || cv.ClassLevel != cls.Level ||
                    cv.School != cls.School || cv.Domain1 != cls.Domain1 || cv.Domain2 != cls.Domain2 ||
                    !cv.MinAbilityMet.SequenceEqual(cls.MinAbilityMet) || !cv.SpellsPerDayLeft.SequenceEqual(cls.SpellsPerDayLeft))
                    throw new InvalidDataException("Lost admitted caster data.");
                if (input.Classes.Length > 1) multiclass = true;
                for (int lv = 0; lv < SpellbookSnapshot.MaxLevels; lv++)
                {
                    if (cv.Memorized[lv].Count != cls.Memorized[lv].Length)
                        throw new InvalidDataException("Lost prepared slots.");
                    foreach (var slot in cv.Memorized[lv])
                    {
                        var raw = cls.Memorized[lv][slot.SlotIdx];
                        if (raw == null) { if (!slot.IsEmpty) throw new InvalidDataException("Filled a hole."); continue; }
                        if (slot.SpellId != raw.SpellId || slot.Meta != raw.MetaType || slot.IsDomain != (raw.IsDomain != 0) ||
                            slot.Readied != (raw.Readied != 0) || SpellbookNative.GetSpellInfo(slot.SpellId) == null)
                            throw new InvalidDataException("Wrong prepared spell.");
                        slots++;
                    }
                    if (cv.SpellbookRestricted)
                    {
                        if (!cv.Known[lv].Select(k => k.SpellId).SequenceEqual(cls.Known[lv]))
                            throw new InvalidDataException("Reordered known spells.");
                        known += cls.Known[lv].Length;
                    }
                    foreach (var entry in cv.Known[lv].Where(k => k.IsDomain))
                    {
                        if (entry.SpellId != input.Domains[cv.Domain1][lv] && entry.SpellId != input.Domains[cv.Domain2][lv])
                            throw new InvalidDataException("Wrong domain spell.");
                        domains++;
                    }
                }
                if (!cv.SpellbookRestricted)
                {
                    // An unrestricted caster can have level access from gain
                    // even when neither slots nor remaining uses show it.
                    const int lv = 1;
                    var available = cv.Known[lv].ToArray();
                    var saved = cls.Memorized[lv];
                    byte gain = cls.GainWithBonus[lv];
                    if (gain == 0 || cls.SpellsPerDayLeft[lv] != 0 || available.Length == 0)
                        throw new InvalidDataException("Missing installed unrestricted level.");
                    cls.Memorized[lv] = [];
                    if (!SpellbookNative.FillSnapshot(snap) || !cv.Known[lv].SequenceEqual(available))
                        throw new InvalidDataException("Slot loss incorrectly removed a granted level.");
                    cls.GainWithBonus[lv] = 0;
                    if (!SpellbookNative.FillSnapshot(snap) || cv.Known[lv].Count != 0)
                        throw new InvalidDataException("Lost gain retained the old level.");
                    cls.Memorized[lv] = saved;
                    cls.GainWithBonus[lv] = gain;
                }
                if (!cv.MemorizesSpells)
                {
                    foreach (var ready in snap.ReadySpells)
                    {
                        if (ready.UsesLeft != cls.SpellsPerDayLeft[ready.SpellLevel] || ready.Info != SpellbookNative.GetSpellInfo(ready.SpellId))
                            throw new InvalidDataException("Wrong spontaneous pool.");
                        spontaneous++;
                    }
                    var item = snap.ReadySpells.First(s => s.UsesLeft > 0);
                    cls.SpellsPerDayLeft[item.SpellLevel] = 0;
                    if (!SpellbookNative.FillSnapshot(snap) ||
                        !snap.ReadySpells.Any(s => s.SpellId == item.SpellId && s.SpellLevel == item.SpellLevel && s.UsesLeft == 0))
                        throw new InvalidDataException("Zero uses removed a spontaneous spell.");
                    cls.SpellsPerDayLeft[item.SpellLevel] = item.UsesLeft;
                }
                if (player.TryGetProperty("withdrawn", out var change))
                {
                    int lv = change.GetProperty("lv").GetInt32(), slot = change.GetProperty("slot").GetInt32();
                    uint spell = change.GetProperty("spell").GetUInt32();
                    int Uses() => snap.ReadySpells.Single(item => item.SpellId == spell).UsesLeft;
                    if (Uses() != player.GetProperty("before").GetInt32() || snap.ReadySpells.Count != 26 ||
                        (snap.OwnedMetaMask & (MetaMagicDef.Empower | MetaMagicDef.Maximize)) != (MetaMagicDef.Empower | MetaMagicDef.Maximize))
                        throw new InvalidDataException("Wrong wizard aggregation or feats.");
                    cls.Memorized[lv][slot] = null;
                    if (!SpellbookNative.FillSnapshot(snap) || snap.Classes.Single() != cv || !cv.Memorized[lv][slot].IsEmpty ||
                        Uses() != player.GetProperty("after").GetInt32() || cv.Memorized[lv][3].SpellId != spell)
                        throw new InvalidDataException("A withdrawal moved a slot or left a stale use.");
                    withdrew = true;
                }
                input.HoveredOid = doorId;
                input.Lock = input.PlayerOid;
                if (!SpellbookNative.FillSnapshot(snap) || snap.Target.Kind != SpellTargetKind.Self || snap.Target.Name != self.OverrideName ||
                    !SpellbookNative.FillSnapshot(snap, doorId) || snap.Target.Kind != SpellTargetKind.Door || snap.Target.Pos != door.Position)
                    throw new InvalidDataException("CX did not honor live lock and latched door.");
                present = false;
                if (!SpellbookNative.FillSnapshot(snap, doorId) || snap.Target.Kind != SpellTargetKind.Self)
                    throw new InvalidDataException("Lost lock on door withdrawal.");
                input.Lock = TargetSnapshot.Invalid;
                if (!SpellbookNative.FillSnapshot(snap) || snap.Target.Oid != TargetSnapshot.Invalid)
                    throw new InvalidDataException("Retained withdrawn door.");
                cls.GainWithBonus = [];
                if (SpellbookNative.FillSnapshot(snap) || snap.Classes.Count != 0 || snap.ReadySpells.Count != 0)
                    throw new InvalidDataException("Accepted incomplete spell gains.");
                players++;
            }
            finally { StandaloneSpellCatalog.Release(input); }
            if (SpellbookNative.FillSnapshot(snap) || snap.Classes.Count != 0 || snap.ReadySpells.Count != 0)
                throw new InvalidDataException("Spell data survived owner release.");
        }
        if (players != 4 || slots != 122 || known != 116 || !withdrew || !multiclass || domains == 0 || spontaneous == 0)
            throw new InvalidDataException($"Missing server pools {players} {slots} {known} {domains} {spontaneous}.");
        Console.WriteLine($"CX spell player reentry={reentry} players={players} slots={slots} known={known} domains={domains} spontaneous={spontaneous} uses=2-1 gain=independent zero=retained target=clean released=all");
    }
}