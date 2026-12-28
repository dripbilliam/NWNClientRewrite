using System.Text.Json;
using CX.Services.Nameplate;

namespace NWNAnalog.Upgrade;

internal static class NameplateStatsCheck
{
    private static JsonElement Read()
    {
        var ids = NameplateService.StandaloneIds();
        var sample = JsonSerializer.SerializeToElement(NameplateService.StandaloneStats(ids.Length));
        if (sample.ValueKind != JsonValueKind.Object || !sample.GetProperty("window").GetBoolean() ||
            sample.GetProperty("enabled").GetBoolean() != NameplateService.Suppressing ||
            sample.GetProperty("tracked").GetInt32() != ids.Length || sample.GetProperty("overflow").GetInt64() != 0 ||
            sample.GetProperty("visible").GetInt32() != sample.GetProperty("rows").GetArrayLength())
            throw new InvalidDataException($"Unexpected CX plate diagnostics {sample}.");
        return sample;
    }

    internal static void Detached()
    {
        if (NameplateService.StandaloneStats(0) != null)
            throw new InvalidDataException("Unobserved nameplate area published diagnostics.");
    }

    internal static void Begin()
    {
        Detached();
        NameplateService.ObserveStandalone();
        var sample = Read();
        if (sample.GetProperty("draws").GetInt64() != 0 || sample.GetProperty("clicks").GetInt64() != 0)
            throw new InvalidDataException("The last area's nameplate counts survived.");
        Quiet(0);
    }

    internal static long Quiet(int tracked)
    {
        var sample = Read();
        if (sample.GetProperty("tracked").GetInt32() != tracked || sample.GetProperty("visible").GetInt32() != 0 ||
            sample.GetProperty("vertices").GetInt32() != 0 || sample.GetProperty("portraits").GetInt32() != 0)
            throw new InvalidDataException($"Undrawn plate reported {sample}.");
        return sample.GetProperty("draws").GetInt64();
    }

    internal static long Drawn(PlateTable.Entry entry, int portraits, bool hit = false)
    {
        var sample = Read();
        long draws = sample.GetProperty("draws").GetInt64();
        if (draws <= 0 || sample.GetProperty("visible").GetInt32() != 1 ||
            sample.GetProperty("portraits").GetInt32() != portraits ||
            sample.GetProperty("held").GetInt32() != (entry.PortraitResref.Length > 0 ? 1 : 0))
            throw new InvalidDataException($"Missing emitted nameplate {sample}.");
        var row = sample.GetProperty("rows")[0];
        if (row.GetProperty("vertices").GetInt32() <= 0 ||
            row.GetProperty("vertices").GetInt32() != sample.GetProperty("vertices").GetInt32() ||
            row.GetProperty("id").GetUInt32() != entry.Id || row.GetProperty("type").GetByte() != entry.Type ||
            row.GetProperty("anchorX").GetSingle() != entry.AnchorX || row.GetProperty("anchorY").GetSingle() != entry.AnchorY ||
            row.GetProperty("damage").GetInt32() != entry.Damage || row.GetProperty("name").GetString() != entry.Name ||
            row.GetProperty("portrait").GetString() != entry.PortraitResref || row.GetProperty("alpha").GetSingle() != entry.Alpha ||
            !row.GetProperty("plated").GetBoolean() || row.GetProperty("bubble").GetBoolean() ||
            row.GetProperty("channel").GetInt32() != -1 || row.GetProperty("lines").GetInt32() != 0 ||
            row.GetProperty("hit").GetBoolean() != hit)
            throw new InvalidDataException($"Plate span mismatch {sample}.");
        return draws;
    }

    internal static (int X, int Y) Hit(PlateTable.Entry entry)
    {
        Drawn(entry, 0, true);
        var row = Read().GetProperty("rows")[0];
        return (row.GetProperty("x").GetInt32(), row.GetProperty("y").GetInt32());
    }

    internal static void Clicks(int expected)
    {
        var sample = Read();
        if (sample.GetProperty("clicks").GetInt64() != expected)
            throw new InvalidDataException($"Expected {expected} accepted name clicks, got {sample}.");
    }
}
