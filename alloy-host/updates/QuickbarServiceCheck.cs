using CX.Framework;
using CX.Services.Quickbar;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class QuickbarServiceCheck
{
    // Run in the isolated profile process. A failed native hook intentionally
    // publishes an unavailable settings group for that process.
    internal static void Original(ExtenderLog log, HookService hooks)
    {
        var windows = UiHost.Windows.ToArray();
        var frames = FrameRegistry.Global;
        if (frames.Sealed || WindowSnap.HasSource(WindowSnap.Order.Quickbar))
            throw new InvalidDataException("Quickbar ownership was not clear.");
        new QuickbarService().Initialize(log, hooks);
        if (!ExtenderLog.TailHas("QuickbarService: standing down as a unit") ||
            !WindowSnap.HasSource(WindowSnap.Order.Quickbar) || !UiHost.Windows.SequenceEqual(windows) ||
            frames.Names(FramePhase.Start).Contains("Quickbar.models") || QuickbarNative.Attach(log, hooks) ||
            QuickbarNative.Panel() != IntPtr.Zero || QuickbarNative.SwapReady)
            throw new InvalidDataException("Recheck the native quickbar requirements.");
        Console.WriteLine("CX quickbar control snap=registered reposition=missing buttons=missing windows=0 models=0");
        WindowSnap.Unregister(WindowSnap.Order.Quickbar);
    }

    internal static void WithoutPanel()
    {
        RustHost.QuickbarRefreshViewport(out int w, out int h);
        if (!GameGate.InGame || TextRig.ViewportW <= 0 || TextRig.ViewportH <= 0 ||
            w != 0 || h != 0 || QuickbarService.SnapRectOut(out _) || QuickbarService.CxShowing)
            throw new InvalidDataException($"Recheck quickbar viewport {w}x{h} vs {TextRig.ViewportW}x{TextRig.ViewportH}.");
        Console.WriteLine($"CX quickbar control game=True window={TextRig.ViewportW}x{TextRig.ViewportH} native={w}x{h} snap=missing");
    }
}