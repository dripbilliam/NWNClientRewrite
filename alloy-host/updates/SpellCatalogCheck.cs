using System.Text;
using System.Text.Json;
using CX.Services.Spellbook;

namespace NWNAnalog.Upgrade;

internal static class SpellCatalogCheck
{
    internal static (string[] Labels, int[] Fields) Read()
    {
        var path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")
            ?? throw new InvalidDataException("Missing spell inputs.");
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
        var labels = doc.RootElement.GetProperty("labels").Deserialize<string[]>()!;
        var fields = doc.RootElement.GetProperty("fields").Deserialize<int[]>()!;
        return (labels, fields);
    }

    internal static void Run(bool reentry)
    {
        var (labels, fields) = Read();
        int rows = fields.Length / 16;
        if (fields.Length != rows * 16 || labels.Length != rows * 5 || rows == 0)
            throw new InvalidDataException("Incomplete spell table.");
        int named = 0, feats = 0, children = 0;
        for (uint i = 0; i < rows; i++)
        {
            if (string.IsNullOrWhiteSpace(labels[i * 5])) continue;
            ++named;
            if ((uint)fields[i * 16 + 15] >> 16 != 0) ++feats;
            if (fields[i * 16 + 7] >= 0) ++children;
            if (SpellbookNative.GetSpellInfo(i) != null)
                throw new InvalidDataException("Unbound CX retained a spell.");
        }
        if (named == 0 || feats == 0 || children == 0)
            throw new InvalidDataException($"No named spells, feats or children {named} {feats} {children}.");
        SpellSnapshotCheck.Run(reentry, labels, fields);
        var input = SpellSnapshotCheck.Wizard(out uint door, out _);
        var other = new SpellbookInput();
        StandaloneSpellCatalog.PublishSession(input, labels, fields);
        try
        {
            MouseTargetCheck.Run(input, door, fields);
            int resolved = 0;
            uint sample = uint.MaxValue;
            for (uint i = 0; i < rows; i++)
            {
                var info = SpellbookNative.GetSpellInfo(i) ?? throw new InvalidDataException($"Lost installed spell {i}.");
                int t = (int)i * 5, f = (int)i * 16;
                bool hasName = !string.IsNullOrWhiteSpace(labels[t]);
                if (info.SpellId != i || info.Defined != hasName ||
                    (hasName ? info.Name != labels[t] : info.Name != $"Spell #{i}") ||
                    Encoding.UTF8.GetString(info.NameUtf8) != info.Name ||
                    info.Desc != labels[t + 1] || !string.Equals(info.Icon, labels[t + 2], StringComparison.OrdinalIgnoreCase) ||
                    info.Range != labels[t + 3] || info.Vs != labels[t + 4] ||
                    info.School != fields[f] || info.TargetType != fields[f + 1] ||
                    info.InnateLevel != fields[f + 2] || info.AllowedMeta != fields[f + 3] ||
                    info.Hostile != (fields[f + 4] != 0) || info.Spontaneous != (fields[f + 5] != 0) ||
                    info.FeatId != unchecked((uint)fields[f + 15]) ||
                    !ReferenceEquals(info, SpellbookNative.GetSpellInfo(i)))
                    throw new InvalidDataException($"Changed installed spell metadata {i}.");
                if (hasName) resolved++;
                if (info.SubSpells.Length == 0) continue;
                foreach (uint child in info.SubSpells)
                    if (child == i || SpellbookNative.GetSpellInfo(child) == null ||
                        !fields.AsSpan(f + 7, 8).Contains((int)child))
                        throw new InvalidDataException($"Lost child of installed spell {i}.");
                if (hasName) sample = i;
            }
            if (resolved != named || sample == uint.MaxValue ||
                SpellbookNative.GetSpellInfo((uint)rows) != null || SpellbookNative.GetSpellInfo(uint.MaxValue) != null)
                throw new InvalidDataException("Missing spells or invalid ID admitted.");

            var saved = SpellbookNative.GetSpellInfo(sample)!;
            try { StandaloneSpellCatalog.Publish(input, labels, fields.AsSpan(1)); throw new Exception("Short spell table accepted."); }
            catch (InvalidDataException) { }
            try { StandaloneSpellCatalog.Bind(input); throw new Exception("Double spell bind accepted."); }
            catch (InvalidOperationException) { }
            try { StandaloneSpellCatalog.Release(other); throw new Exception("Foreign spell release accepted."); }
            catch (InvalidOperationException) { }
            if (SpellbookNative.GetSpellInfo(sample) != saved) throw new InvalidDataException("Lost current spell cache.");

            // Change one installed row without changing the ID. Include holes,
            // a self edge, a repeated real child and an invalid master for CX.
            var changed = (int[])fields.Clone();
            int row = (int)sample * 16;
            int childId = (int)saved.SubSpells[0];
            changed[row + 6] = rows;
            new[] { -1, childId, (int)sample, rows, -1, childId, -1, -1 }.CopyTo(changed, row + 7);
            var renamed = (string[])labels.Clone();
            renamed[sample * 5] = "Éclair";
            StandaloneSpellCatalog.Publish(input, renamed, changed);
            var fresh = SpellbookNative.GetSpellInfo(sample);
            if (fresh == null || fresh == saved || fresh.Name != "Éclair" || fresh.MasterSpellId != sample ||
                !fresh.SubSpells.SequenceEqual(new[] { (uint)childId, (uint)childId }))
                throw new InvalidDataException("CX failed to replace the active spell table.");
            StandaloneSpellCatalog.Publish(input, labels, fields);
            if (SpellbookNative.GetSpellInfo(sample)?.Name != saved.Name)
                throw new InvalidDataException("Stale spell after catalog restore.");
        }
        finally { StandaloneSpellCatalog.Release(input); }

        for (uint i = 0; i < rows; i++)
            if (SpellbookNative.GetSpellInfo(i) != null)
                throw new InvalidDataException("Spell survived release.");
        Console.WriteLine($"CX spell catalog reentry={reentry} rows={rows} named={named} high={feats} parents={children} refresh=clean invalid=refused released=all");
    }
}