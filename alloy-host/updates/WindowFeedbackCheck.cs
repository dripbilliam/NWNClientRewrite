using CX.Alloy;
using CX.Framework;
using CX.Services.Nui;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class WindowFeedbackCheck
{
    internal static void Run(nint ctx, int x, int y, Action<bool> draw, Action empty)
    {
        var owner = NuiHapticsService.ReadFeedback();
        if (!GameGate.InGame || NuiHapticsService.FeedbackOwner != ctx ||
            !NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8) ||
            owner.Shadow?.Layer != UiLayer.BelowNui || owner.Press?.Layer != UiLayer.AboveNui ||
            !UiHost.Windows.Contains(owner.Press) || !UiHost.Windows.Contains(owner.Shadow))
            throw new InvalidDataException("Missing child feedback registration.");

        bool sounds = NuiKnobs.NuiSounds.V, audio = UiKnobs.Sounds.V;
        bool shadows = NuiKnobs.WindowShadows.V, feedback = NuiKnobs.PressFeedback.V;
        var sink = UiSound.Sink;
        var clock = UiSound.Clock;
        var cues = new List<string>();
        long now = System.Diagnostics.Stopwatch.GetTimestamp();
        try
        {
            NuiKnobs.NuiSounds.SetTransient(true);
            UiKnobs.Sounds.SetTransient(true);
            NuiKnobs.WindowShadows.SetTransient(true);
            NuiKnobs.PressFeedback.SetTransient(true);
            UiSound.Sink = cues.Add;
            UiSound.Clock = () => now;
            NuiHapticsService.OnPress(x, y);
            draw(false);
            var pressed = NuiHapticsService.ReadFeedback();
            if (!pressed.Held || !pressed.Inside || pressed.Feedback?.VertexCount != 30 ||
                !Submitted(owner.Press, pressed.Feedback) || !cues.SequenceEqual([UiSound.Button]))
                throw new InvalidDataException($"Incorrect CX press {pressed.Feedback?.VertexCount} {string.Join(',', cues)}.");
            NuiHapticsService.OnMotion(-1, -1);
            draw(false);
            if (NuiHapticsService.ReadFeedback().Inside || Submitted(owner.Press, pressed.Feedback))
                throw new InvalidDataException("Retained the press after exit.");
            NuiHapticsService.OnMotion(x, y);
            NuiHapticsService.OnRelease(x, y);
            if (NuiHapticsService.ReadFeedback().Held || (UiMotion.Enabled && !NuiHapticsService.ReadFeedback().Pulse))
                throw new InvalidDataException("Missing CX release.");
            NuiHapticsService.Cancel();
            if (NuiHapticsService.ReadFeedback().Pulse)
                throw new InvalidDataException("Retained release after cancellation.");

            float open = Shadow(false), folded = Shadow(true), restored = Shadow(false);
            Console.WriteLine($"CX feedback live hit=third press=30 motion=outside release=clean bottom={open},{folded},{restored}");
            if (open != restored || folded >= open || cues.Count != 1)
                throw new InvalidDataException("Window collapse changed sounds or kept the full shadow.");
            NuiKnobs.WindowShadows.SetTransient(false);
            draw(false);
            if (NuiHapticsService.ReadFeedback().Framed != 0)
                throw new InvalidDataException("Disabled frame shadows were retained.");
            now += System.Diagnostics.Stopwatch.Frequency;
            empty();
            now += System.Diagnostics.Stopwatch.Frequency;
            draw(false);
            if (!cues.SequenceEqual([UiSound.Button, UiSound.Close, UiSound.Open]))
                throw new InvalidDataException($"Unexpected feedback sounds {string.Join(',', cues)}.");
            NuiKnobs.NuiSounds.SetTransient(false);
            NuiHapticsService.OnPress(x, y);
            NuiHapticsService.Cancel();
            if (cues.Count != 3 || NuiHapticsService.ReadFeedback().Held)
                throw new InvalidDataException("Disabled feedback played or press survived cancel.");
            Console.WriteLine("CX feedback cues=button,close,open settings=live cancel=clean");
        }
        finally
        {
            NuiHapticsService.Cancel();
            UiSound.Sink = sink;
            UiSound.Clock = clock;
            NuiKnobs.NuiSounds.SetTransient(sounds);
            UiKnobs.Sounds.SetTransient(audio);
            NuiKnobs.WindowShadows.SetTransient(shadows);
            NuiKnobs.PressFeedback.SetTransient(feedback);
        }

        float Shadow(bool collapsed)
        {
            draw(collapsed);
            var output = NuiHapticsService.ReadFeedback();
            if (output.Framed != 1 || output.Shadows == null || !Submitted(owner.Shadow, output.Shadows))
                throw new InvalidDataException($"Missing CX child shadow folded={collapsed} frames={output.Framed} verts={output.Shadows?.VertexCount}.");
            float bottom = 0;
            var v = output.Shadows.AsSpan();
            for (int i = 1; i < v.Length; i += VertexBatch.Floats) bottom = Math.Max(bottom, v[i]);
            return bottom;
        }
    }

    internal static bool Submitted(Window window, VertexBatch batch)
    {
        var layer = UiHostService.Windows(window.DrawBand);
        return batch.VertexCount > 0 && layer.Verts.AsSpan(0, layer.VertN).IndexOf(batch.AsSpan()) >= 0;
    }
}
