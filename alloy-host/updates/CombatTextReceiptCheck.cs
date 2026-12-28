using System.Text;
using System.Text.Json;
using CX.Framework;
using CX.Services.CombatText;
using CX.Services.Nameplate;

namespace NWNAnalog.Upgrade;

internal static class CombatTextReceiptCheck
{
    private sealed record Receipt(uint Id, byte[] Line, string Font, float[] Rgb, long[]? Witness, int Serial);

    // These are independent sessions. Neither packet authorizes a delivery to
    // the later Wizard disclosure, even though the object number is the same.
    internal static void Original(PlateObject actor, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_COMBAT_REPORTS") is not { Length: > 0 }) return;
        string path = Environment.GetEnvironmentVariable("NWNANALOG_PLATE_RECEIPTS")!;
        using var data = JsonDocument.Parse(File.ReadAllBytes(path + ".bands"));
        var notes = data.RootElement.GetProperty("combat").Deserialize<Receipt[]>(JsonSerializerOptions.Web)!;
        if (notes.Length != 2 || notes.Any(n => n.Id != uint.MaxValue || !n.Rgb.SequenceEqual(new float[] { 1, 1, 1 })) ||
            notes[0].Witness != null || notes[0].Serial != 0 || notes[0].Font != "fnt_floaty_smal" ||
            !notes[0].Line.AsSpan().SequenceEqual(Convert.FromBase64String("PGP/AQE+MzwvYz4=")) ||
            !CombatTextNative.IsDamageFont(notes[0].Font) || notes[1].Font != "fnt_galahad14" ||
            CombatTextNative.IsDamageFont(notes[1].Font) || notes[1].Serial != 5 ||
            notes[1].Witness is not [uint.MaxValue, 6, 6] || Encoding.Latin1.GetString(notes[1].Line) != "NATIVE_SCRIPT94_ECHO")
            throw new InvalidDataException("Combat text packet, serial or CX font classification mismatch.");
        if (!CombatTextService.StandaloneActive || !NameplateService.Suppressing ||
            !WindowPlateInputs.AnchorRaw(actor, out _, out _) || NameplateNative.GameObject(actor.Id) != 0 ||
            RustHost.CombatTextArmed() || !CombatTextKnobs.G.Status!().Contains("live=0 overflow=0"))
            throw new InvalidDataException("Recheck native hook and standalone anchor ownership.");
        present();
        if (RustHost.CombatTextArmed() || !CombatTextKnobs.G.Status!().Contains("live=0 overflow=0"))
            throw new InvalidDataException("Unexpected combat text from font classification alone.");
        Console.WriteLine("CX combat packets damage=3 banner=94 serial=5 fonts=matched anchor=available gameObject=absent hook=off live=0");
    }
}
