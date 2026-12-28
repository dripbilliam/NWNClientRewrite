using CX.Framework;
using CX.Services.Nameplate;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class NameplateWindowCheck
{
    private static bool Advertised() =>
        Capabilities.Collect(Product.Version).Any(e => e.Name == "cx_cap_nameplate");

    internal static void Original(ExtenderLog log, HookService hooks)
    {
        var before = UiHost.Windows.ToArray();
        new NameplateService().Initialize(log, hooks);
        if (!UiHost.Windows.SequenceEqual(before) || RustHost.NameplateArmed() ||
            NameplateService.Suppressing || RustHost.NameplateChatHooked() || Advertised())
            throw new InvalidDataException("Recheck native nameplate admission without the original game.");
        Console.WriteLine($"CX nameplate original ready={NameplateNative.Ready} armed=False windows=0 advertised=False");
    }

    internal static void OriginalWindow(bool reentry, Action present)
    {
        if (!GameGate.InModule || !TextRig.Ready || !NameplateKnobs.Enabled.V)
            throw new InvalidDataException("Missing nameplate session, atlas or enabled option.");
        var before = UiHost.Windows.ToArray();
        int generation = RustHost.BandWordsGeneration();
        var window = NameplateService.NewWindow();
        try
        {
            if (window.Focusable || window.Layer != UiLayer.UnderGui || window.HitTestOverride != null ||
                window.DrawContent == null || window.OnMouseButton == null ||
                !UiHost.Windows.Except(before).SequenceEqual([window]))
                throw new InvalidDataException("Unexpected native nameplate window.");
            present();
            int invalidations = RustHost.BandWordsGeneration() - generation;
            Console.WriteLine($"CX nameplate original window reentry={reentry} invalidations={invalidations} armed={RustHost.NameplateArmed()} suppress={NameplateService.Suppressing} advertised={Advertised()}");
            if ((!reentry && invalidations != 1) || RustHost.NameplateArmed() ||
                NameplateService.Suppressing || Advertised())
                throw new InvalidDataException("Recheck nameplate admission through the original window.");
        }
        finally { UiHost.Unregister(window); }
        if (!UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("Original nameplate window leaked.");
    }
}
