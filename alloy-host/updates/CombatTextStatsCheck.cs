using System.Text.Json;
using CX.Services.CombatText;
using CX.Services.Nameplate;

namespace NWNAnalog.Upgrade;

internal static class CombatTextStatsCheck
{
    internal static void Detached()
    {
        if (CombatTextService.StandaloneStats() != null)
            throw new InvalidDataException("Unobserved combat area published a sample.");
    }

    internal static void Begin()
    {
        Detached();
        CombatTextService.ObserveStandalone();
        try
        {
            CombatTextService.ObserveStandalone();
            throw new InvalidDataException("Duplicate combat observer attached.");
        }
        catch (InvalidOperationException e) when (e.Message == "Expected an unobserved combat window.") { }
        var sample = Read();
        foreach (string name in new[] { "damage", "banners", "live", "pending", "expired", "withdrawn",
            "overflow", "draws", "vertices", "submittedDamage", "submittedBanners" })
            if (sample.GetProperty(name).GetInt64() != 0) throw new InvalidDataException($"Retained {name}.");
    }

    private static JsonElement Read()
    {
        var sample = JsonSerializer.SerializeToElement(CombatTextService.StandaloneStats());
        if (sample.ValueKind != JsonValueKind.Object || !sample.GetProperty("window").GetBoolean() ||
            sample.GetProperty("enabled").GetBoolean() != (NameplateService.Suppressing && CombatTextKnobs.Enabled.V) ||
            sample.GetProperty("live").GetInt32() != sample.GetProperty("rows").GetArrayLength() ||
            sample.GetProperty("overflow").GetInt64() != 0)
            throw new InvalidDataException($"Invalid combat sample {sample}.");
        return sample;
    }

    internal static long Check(PlateIdentity key, FloatyKind kind, int accepted, int withdrawn,
        int live, int vertices, int pending = 0, int expired = 0, int submitted = -1)
    {
        var sample = Read();
        bool damage = kind == FloatyKind.Damage;
        long Count(string name) => sample.GetProperty(name).GetInt64();
        if (Count("live") != live || Count("pending") != pending || Count("withdrawn") != withdrawn ||
            Count("expired") != expired || Count("damage") != (damage ? accepted : 0) ||
            Count("banners") != (damage ? 0 : accepted) || Count("vertices") != vertices ||
            Count("damageVertices") != (damage ? vertices : 0) || Count("bannerVertices") != (damage ? 0 : vertices) ||
            Count(damage ? "submittedBanners" : "submittedDamage") != 0 ||
            Count(damage ? "submittedDamage" : "submittedBanners") < vertices ||
            (submitted >= 0 && Count(damage ? "submittedDamage" : "submittedBanners") != submitted) ||
            (vertices > 0 && Count("draws") <= 0))
            throw new InvalidDataException($"Unexpected combat counts {sample}.");
        int index = 0, total = 0;
        foreach (var row in sample.GetProperty("rows").EnumerateArray())
        {
            int count = row.GetProperty("vertices").GetInt32();
            if (row.GetProperty("id").GetUInt32() != key.Id || row.GetProperty("kind").GetString() != kind.ToString() ||
                row.GetProperty("nativeLifetime").GetInt64() != key.NativeLifetime ||
                row.GetProperty("knownLifetime").GetInt64() != key.KnownLifetime ||
                // The stacked control repeats a single, independently measured receipt.
                row.GetProperty("stack").GetInt32() != index++ || count * live != vertices)
                throw new InvalidDataException($"Unexpected current combat row {row}.");
            total += count;
        }
        if (total != vertices) throw new InvalidDataException("Slot counts differ from recorded geometry.");
        return Count("draws");
    }
}
