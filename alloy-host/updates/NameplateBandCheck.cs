using System.Text.Json;
using CX.Framework;
using CX.Services.Nameplate;

namespace NWNAnalog.Upgrade;

internal static class NameplateBandCheck
{
    private sealed record Source(long Revision, string[] Cells, int[] Refs, string[] Words);

    internal static void CheckOriginal(PlateInput input, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS") is not { Length: > 0 } path) return;
        var rows = JsonSerializer.Deserialize<Source>(File.ReadAllBytes(path + ".bands"), JsonSerializerOptions.Web)!;
        if (rows.Revision <= 0 || rows.Cells.Length != 6 || rows.Words.Length != rows.Cells.Length ||
            rows.Words.Any(string.IsNullOrEmpty) || !rows.Refs.SequenceEqual(Enumerable.Range(6409, 6)))
            throw new InvalidDataException("Recheck installed damagelevels and language.");
        input.TextRevision = rows.Revision;
        input.DamageWords = new string?[256];
        rows.Words.CopyTo(input.DamageWords, 0);
        Span<int> refs = stackalloc int[256];
        int count = RustHost.BandWordsReadStrrefs(refs);
        var first = Native.TlkText((uint)rows.Refs[0]);
        int gen = RustHost.BandWordsGeneration();
        BandWords.Stale();
        present();
        if (count != -1 || first != "6409" || first == rows.Words[0] ||
            RustHost.BandWordsGeneration() != gen + 1 || BandWords.Current.Length != 0 ||
            BandWords.CurrentCaptions.Length != 0)
            throw new InvalidDataException("Recheck original CX damage table access.");
        Console.WriteLine($"CX damage original installed={rows.Words.Length} rust={count} tlk={first} generation=advanced captions=0");
    }
}
