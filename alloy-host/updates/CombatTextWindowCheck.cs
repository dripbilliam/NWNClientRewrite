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

    private static float PeakRequest()
    {
        var status = CombatTextKnobs.G.Status;
        if (status?.Method.DeclaringType != typeof(CombatTextService))
            throw new InvalidDataException("No CX combat text status callback.");
        string text = status();
        int at = text.LastIndexOf(" @ ", StringComparison.Ordinal);
        int end = text.LastIndexOf("px", StringComparison.Ordinal);
        string face = CombatTextKnobs.Text.Typeface.V;
        if (at < 0 || end <= at + 3 || !text.Contains("live=0 overflow=0 peakface=") ||
            !float.TryParse(text.AsSpan(at + 3, end - at - 3), System.Globalization.CultureInfo.InvariantCulture, out var px) ||
            !(px > 0) || !TextRig.Asks(face, px) || TextRig.BakedFace(face, px) == null)
            throw new InvalidDataException($"Missing CX combat text face. {text}");
        return px;
    }

    internal static void Run(ExtenderLog log, Action present, Action checkNameplates)
    {
        Original(present);
        var before = UiHost.Windows.ToArray();
        var scale = CombatTextKnobs.BannerSize;
        if (!KnobFile.Holding || scale.Enforced || CombatTextService.StandaloneActive)
            throw new InvalidDataException("Occupied combat text policy or window.");
        Window? window = null;
        float original = 0, changed = 0;
        CombatTextService.InstallStandalone(log);
        try
        {
            window = UiHost.Windows.Except(before).Single();
            if (!CombatTextService.StandaloneActive || RustHost.CombatTextArmed() ||
                window.Focusable || window.Layer != UiLayer.UnderGui || window.HitTestOverride != null ||
                window.DrawContent?.Method.DeclaringType != typeof(CombatTextService) ||
                InteractFeedbackCheck.Vertices(window, present) != 0)
                throw new InvalidDataException("Invalid initial combat text window.");
            try
            {
                CombatTextService.InstallStandalone(log);
                throw new InvalidDataException("Duplicate combat text owner accepted.");
            }
            catch (InvalidOperationException e) when (e.Message == "Combat text already has a window owner.") { }
            original = PeakRequest();
            if (!scale.Enforce("1.7")) throw new InvalidDataException("Combat banner scale denied.");
            try
            {
                changed = PeakRequest();
                if (original == changed || TextRig.Asks(CombatTextKnobs.Text.Typeface.V, original))
                    throw new InvalidDataException("Combat text did not exchange the peak face.");
            }
            finally { scale.Release(); }
            if (PeakRequest() != original || TextRig.Asks(CombatTextKnobs.Text.Typeface.V, changed))
                throw new InvalidDataException("Combat text did not restore its original peak face.");
            checkNameplates();
            if (PeakRequest() != original || UiHost.Windows.Except(before).Single() != window)
                throw new InvalidDataException("Nameplate teardown retired the combat window.");
        }
        finally { CombatTextService.ReleaseStandalone(); }
        CombatTextService.ReleaseStandalone();
        CombatTextService.RequestPeakFace();
        if (CombatTextService.StandaloneActive || RustHost.CombatTextArmed() ||
            CombatTextKnobs.G.Status != null || window.DrawContent != null ||
            TextRig.Asks(CombatTextKnobs.Text.Typeface.V, original) || !UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("Retained combat text face, callback or window.");
        Console.WriteLine($"CX combat window=UnderGui duplicate=refused hook=off face={original}/{changed}/{original} release=clean");
    }
}
