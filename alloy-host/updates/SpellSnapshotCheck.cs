using System.Text.Json;
using CX.Services.Spellbook;

namespace NWNAnalog.Upgrade;

internal static class SpellSnapshotCheck
{
    internal static void Run(bool reentry)
    {
        string file = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")
            ?? throw new InvalidDataException("Missing installed player data.");
        using var data = JsonDocument.Parse(File.ReadAllBytes(file));
        var snap = new SpellbookSnapshot();
        int players = 0, slots = 0, known = 0;
        foreach (var player in data.RootElement.EnumerateArray())
        {
            var facts = player.GetProperty("facts");
            if (facts.GetProperty("playerOid").GetUInt32() is 0 or TargetSnapshot.Invalid)
                throw new InvalidDataException("Missing registered player.");
            foreach (var c in facts.GetProperty("classes").EnumerateArray())
            {
                foreach (var row in c.GetProperty("memorized").EnumerateArray())
                    foreach (var slot in row.EnumerateArray())
                    {
                        if (slot.ValueKind == JsonValueKind.Null) continue;
                        var id = slot.GetProperty("spellId").GetUInt32();
                        if (SpellbookNative.GetSpellInfo(id) == null)
                            throw new InvalidDataException("Missing prepared spell.");
                        slots++;
                    }
                foreach (var row in c.GetProperty("known").EnumerateArray())
                    foreach (var item in row.EnumerateArray())
                    {
                        if (SpellbookNative.GetSpellInfo(item.GetUInt32()) == null)
                            throw new InvalidDataException("Missing known spell.");
                        known++;
                    }
            }
            // The unchanged API takes only an output and an optional latched
            // target. Even with the catalog present, no player input exists.
            if (SpellbookNative.FillSnapshot(snap) || snap.Classes.Count != 0 || snap.ReadySpells.Count != 0)
                throw new InvalidDataException("Unexpected original game player.");
            players++;
        }
        if (players != 4 || known == 0 || slots == 0) throw new InvalidDataException("Missing spell pools.");
        Console.WriteLine($"CX spell player control reentry={reentry} players={players} slots={slots} known={known} snapshots=0");
    }
}