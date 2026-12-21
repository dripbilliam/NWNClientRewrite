using CX.Framework;
using CX.Services.Camera;
using CX.Services.Hotkeys;

namespace NWNAnalog.AlloyHost;

// Process-isolated negative and lifecycle checks of the actual CX receiver.
// No game socket or player profile. These do not replace a server trial.
internal static class ServerLinkCheck
{
    internal static string Run()
    {
        var log = new ExtenderLog();
        FreeCameraService.RegisterStandalone(log);
        var master = FreeCam.Enabled;
        bool initial = master.V;
        var events = new List<(byte Minor, string Body)>();
        void Require(bool ok, string stage)
        {
            if (!ok) throw new InvalidOperationException("CX server link check failed at " + stage);
        }
        void Open() => HotkeyServerLinkService.StartStandalone(log, (minor, body) => events.Add((minor, body)));
        bool Feed(ReadOnlySpan<byte> bytes) => HotkeyServerLinkService.ReceiveStandalone(bytes);
        Require(initial && !master.Enforced && ServerPolicy.Count == 0 && ServerPolicy.Send == null, "clean startup");
        Open();
        try
        {
            Require(!Feed([]) && !Feed([80,54]) && !Feed([112,54,71]) && !Feed([80,54,2]), "non-CX envelopes");
            Require(Feed([80,54,68]) && Feed("P6B102,103"u8) && HotkeyStore.Armed.Count == 0 &&
                HotkeyStore.Consented.Count == 0 && events.Count == 0, "unapproved proposal");
            Require(Feed("P6Gfree.enabled=0\n"u8) && master.Enforced && !master.V &&
                ServerPolicy.Count == 1 && !FreeCam.Enter.Enabled!(), "hold");
            var refused = RustHost.FreeCamToggle();
            Require(refused.Outcome == 2 && refused.RefusalKind == 6, "disabled by server");
            Require(Feed("P6Gfree.enabled=\n"u8) && !master.Enforced && master.V == initial &&
                FreeCam.Enter.Enabled!(), "release");
            Require(Feed("P6Gfree.enabled=invalid\n"u8) && !master.Enforced && master.V == initial, "invalid value");
            Require(ServerPolicy.Emit("inspect", "7") && events.Count == 1 &&
                events[0] == (ServerPolicy.EventMinor, "inspect;7"), "outbound event");
            Require(Feed("P6Gfree.enabled=0\n"u8) && master.Enforced, "hold before disconnect");
        }
        finally { HotkeyServerLinkService.StopStandalone(); }
        Require(!master.Enforced && master.V == initial && ServerPolicy.Count == 0 &&
            !ServerPolicy.Emit("inspect", "8") && events.Count == 1, "retirement");
        bool accepted;
        try { accepted = Feed("P6Gfree.enabled=0\n"u8); }
        catch (InvalidOperationException) { accepted = false; }
        Require(!accepted && !master.Enforced, "late delivery");
        Open();
        try
        {
            Require(!master.Enforced && master.V == initial && ServerPolicy.Count == 0 &&
                HotkeyStore.Armed.Count == 0 && HotkeyStore.Consented.Count == 0, "readmission");
            Require(Feed("P6Gfree.enabled=0\n"u8) && master.Enforced &&
                Feed("P6Gfree.*=\n"u8) && !master.Enforced, "wildcard release");
        }
        finally { HotkeyServerLinkService.StopStandalone(); }
        return "CX server link passed envelope, consent refusal, camera toggle, event, withdrawal and readmission checks.";
    }
}
