using CX.Framework;
using CX.Services.CombatText;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class CombatTextWindowCheck
{
    internal static void Original(Action present)
    {
        if (!GameGate.InGame || !TextRig.Ready || !UiHostService.StandaloneActive ||
            RustHost.CombatTextArmed() || CombatTextKnobs.G.Status != null ||
            UiHost.Windows.Any(w => w.DrawContent?.Method.DeclaringType == typeof(CombatTextService)))
            throw new InvalidDataException("Recheck original combat text startup in the active area.");
        var before = UiHost.Windows.ToArray();
        var window = CombatTextService.NewWindow();
        try
        {
            int epoch = TextRig.AtlasEpoch;
            CombatTextService.RequestPeakFace();
            if (TextRig.AtlasEpoch != epoch || !UiHost.Windows.Contains(window) || window.Focusable ||
                window.Layer != UiLayer.UnderGui || window.DrawContent?.Method.DeclaringType != typeof(CombatTextService) ||
                InteractFeedbackCheck.Vertices(window, present) != 0 ||
                CombatTextKnobs.G.Status != null || RustHost.CombatTextArmed())
                throw new InvalidDataException("Recheck the combat text window without the game hook.");
        }
        finally { UiHost.Unregister(window); }
        if (!UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("Original combat text window retained.");
        Console.WriteLine("CX combat original hook=off window=absent factory=UnderGui status=absent callback=quiet released=1");
    }
}
