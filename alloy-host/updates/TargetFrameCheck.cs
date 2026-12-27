using CX.Framework;
using CX.Services.Camera;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class TargetFrameCheck
{
    private static bool _examined;

    internal static void Run(ExtenderLog log, HookService hooks, Action present)
    {
        if (_examined) return;
        _examined = true;
        var before = UiHost.Windows.ToArray();
        bool started = RustHost.TabTargetInit(hooks);
        if (started || TabTargetService.Active || CameraService.App() != IntPtr.Zero)
            throw new InvalidOperationException("Unexpected original game access in standalone target check.");

        TabTargetFrame.Init(log);
        var frame = UiHost.Windows.Except(before).Single();
        try
        {
            present();
            if (frame.Frame == null || frame.Z >= 0 || !frame.CapturesPointer || frame.W != 0 || frame.H != 0)
                throw new InvalidDataException("Unexpected stock CX target frame.");
        }
        finally { UiHost.Unregister(frame); }

        // The public host removal does not retire the service's own session.
        TabTargetFrame.Init(log);
        if (!UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("Stock target frame has acquired standalone re-entry.");
        Console.WriteLine("CX stock target engine=absent start=refused frame=0x0 reentry=refused");
    }
}