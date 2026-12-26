using System.Text.Json;
using CX.Services.Spellbook;

namespace NWNAnalog.Upgrade;

internal static class SpellCatalogCheck
{
    internal static void Run(bool reentry)
    {
        var path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")
            ?? throw new InvalidDataException("Missing spell inputs.");
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
        var labels = doc.RootElement.GetProperty("labels").Deserialize<string[]>()!;
        var fields = doc.RootElement.GetProperty("fields").Deserialize<int[]>()!;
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
        Console.WriteLine($"CX spell inputs reentry={reentry} rows={rows} named={named} high={feats} parents={children} unbound=0");
    }
}