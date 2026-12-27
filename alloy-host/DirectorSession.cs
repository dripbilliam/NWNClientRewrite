using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Graphics.Rhi;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static DirectorWriter? _lastDirector;
    internal static bool DirectorActive => _area?.Director != null;
    internal static bool DirectorBusy => _lastDirector is { Completion.IsCompleted: false };
    internal static bool CanCapture => _area is { Ready: true, WorldShown: true } && !DirectorActive && !DirectorBusy && _loading == null;
    internal static string DirectorStatus => DirectorActive ? "Recording area" :
        DirectorBusy ? "Saving take…" : _lastDirector == null ? "Director" :
        _lastDirector.Failed ? "Incomplete take" : "Saved " + _lastDirector.TakeId[..8];
    internal static void TrackDirector(DirectorWriter writer) => _lastDirector = writer;

    internal static void ControlDirector(string command)
    {
        if (_area is not { } area) return;
        try
        {
            if (command == "stop") area.EndDirector("stop");
            else if (CanCapture && command is "snapshot" or "take")
                area.BeginDirector(command == "snapshot", "live");
        }
        catch (Exception ex) { DirectorFailure(area, ex); }
    }

    private static void DirectorFailure(LiveArea area, Exception error)
    {
        area.Director?.Abort();
        area.EndDirector("error");
        Console.Error.WriteLine($"Director capture incomplete ({error.GetType().Name}).");
    }

    // The extension is called separately after Draw succeeds. A missing asset
    // or rejected observation can never turn an accepted draw into a failed one.
    [UnmanagedCallersOnly]
    public static int DirectorInput(int generation, byte* payload)
    {
        if (_area is not { } area || generation != area.Generation ||
            _owner != Environment.CurrentManagedThreadId) return 4;
        try
        {
            string input = Text(payload);
            switch (input)
            {
                case "pending": return area.DirectorPending ? 1 : 0;
                case "poll":
                    return DirectorActive ? 1 : DirectorBusy ? 2 : _lastDirector?.Failed == true ? 3 : 0;
                case "take":
                case "snapshot":
                case "replay":
                    if (DirectorActive || DirectorBusy || !area.Ready) return 4;
                    if (_ui == 0 && Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK") == "1")
                        area.BeginDirector(input == "snapshot", "private_area_check");
                    else if (_ui != 0 && input == "replay" && Environment.GetEnvironmentVariable("NWNANALOG_DIRECTOR_REPLAY") == "1")
                        area.BeginDirector(false, "offline_replay");
                    else return 4;
                    break;
                case "stop":
                    area.EndDirector("stop");
                    break;
                default:
                    area.SupplyDirector(input);
                    break;
            }
            return 0;
        }
        catch (Exception ex) { DirectorFailure(area, ex); return 3; }
    }

    // A private headless world pass, using the project's existing readback
    // harness. Only a successful CX render creates a sample boundary.
    [UnmanagedCallersOnly]
    public static int DirectorTrial(int generation, long controlled, double delta, double x, double y, double z)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area || area.Generation != generation ||
                Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK") != "1")
                throw new InvalidOperationException("Director trial requires its own offscreen world.");
            const int w = 480, h = 270;
            PresentTarget.Ensure(w, h);
            var dir = Vector3.Normalize(new Vector3(0, 1, -.9f));
            var eye = new Vector3((float)x, (float)y, (float)z) - dir * 14;
            var rot = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, dir, Vector3.UnitZ));
            area.PreparePresentation(checked((uint)controlled), (float)delta);
            _ = TilePixelCheck.ReadFrame(area, _vk!, eye, rot, 50, (float)delta);
            area.DirectorBoundary(w, h, delta, null);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
