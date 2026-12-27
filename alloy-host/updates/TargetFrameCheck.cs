using CX.Framework;
using CX.Services.Camera;
using CX.Services.Nameplate;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class TargetFrameCheck
{
    internal static void Run(ExtenderLog log, Action present, Action exercise)
    {
        var before = UiHost.Windows.ToArray();
        var targets = new PlateInput();
        PlateObject? Read(uint id) => targets.Objects.GetValueOrDefault(id);
        Window? previous = null;
        for (int visit = 0; visit < 2; ++visit)
        {
            TabTargetFrame.InstallStandalone(log, Read);
            try
            {
                var frame = UiHost.Windows.Except(before).Single();
                if (frame != TabTargetFrame.StandaloneWindow || frame == previous || frame.Frame == null ||
                    frame.Z >= 0 || !frame.CapturesPointer || frame.Focusable)
                    throw new InvalidDataException("Missing or reused CX target window.");
                previous = frame;
                try
                {
                    TabTargetFrame.InstallStandalone(log, Read);
                    throw new InvalidDataException("Accepted overlapping target windows.");
                }
                catch (InvalidOperationException e) when (e.Message == "Target frame already registered.") { }
                if (visit == 0) exercise();
                present();
                if (TabTargetService.Lock != 0 || frame.W != 0 || frame.H != 0 ||
                    TabTargetFrame.StandaloneVertices != 0 || TabTargetFrame.StandaloneIdentity != default ||
                    TabTargetFrame.Dragging || UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner ||
                    !UiHost.Windows.Contains(frame) || UiHost.Windows.Count != before.Length + 1)
                    throw new InvalidDataException("Idle target frame took input, retained a target or changed owners.");
            }
            finally
            {
                TabTargetFrame.ReleaseStandalone();
                TabTargetFrame.ReleaseStandalone();
            }
            if (!UiHost.Windows.SequenceEqual(before) || TabTargetFrame.StandaloneWindow != null ||
                TabTargetFrame.Dragging || UiHost.HasPointerGrab || TextRig.RecordingPortrait != null)
                throw new InvalidDataException("Target frame survived its area.");
        }
        Console.WriteLine("CX target frame admissions=2 duplicate=refused unlocked=hidden chat-grabs=preserved release=clean");
    }
}