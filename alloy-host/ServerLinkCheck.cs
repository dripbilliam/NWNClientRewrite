using CX.Framework;
using CX.Services.Camera;
using CX.Services.Hotkeys;
#if NWNANALOG_STANDALONE
using FreeCam = CX.Services.Camera.PhotoMode;
#endif

namespace NWNAnalog.AlloyHost;

// Process-isolated negative and lifecycle checks of the actual CX receiver.
// No game socket or player profile. These do not replace a server trial.
internal static class ServerLinkCheck
{
    internal static string Run()
    {
        var log = new ExtenderLog();
#if NWNANALOG_STANDALONE
        RustHost.Attach(log);
        KnobGroup.Log = log;
        using var owner = new RendererSession(log);
        new PhotoModeService().Initialize(log, owner.Hooks);
#else
        FreeCameraService.RegisterStandalone(log);
#endif
        var master = FreeCam.Enabled;
        bool initial = master.V;
        var events = new List<(byte Minor, string Body)>();
        void Require(bool ok, string stage)
        {
            if (!ok) throw new InvalidOperationException("CX server link check failed at " + stage);
        }
        var announced = new List<(string, int)>();
        int contacts = 0;
        void Open()
        {
            HotkeyServerLinkService.StartStandalone(log, (minor, body) => events.Add((minor, body)));
            HotkeyHandshakeService.AcceptStandalone((name, value) => announced.Add((name, value)), (minor, ascii) =>
            {
                Require(minor == HotkeyProtocol.AbuseContactMinor && ascii == HotkeyProtocol.AbuseContact,
                    "original CX contact");
                ++contacts;
            });
            Require(announced.Count >= 2 && announced[0] == ("CX_ENABLED", 1) &&
                announced.Skip(1).SequenceEqual(Capabilities.Collect(Product.Version)), "live login properties");
            Require(contacts == (HotkeyProtocol.AbuseContact.Length == 0 ? 0 : 1), "contact once");
        }
        void Close()
        {
            HotkeyHandshakeService.StopStandalone();
            HotkeyServerLinkService.StopStandalone();
            announced.Clear();
            contacts = 0;
            Capabilities.Refresh();
            Require(announced.Count == 0, "stale property output");
        }
        bool Feed(ReadOnlySpan<byte> bytes) => HotkeyServerLinkService.ReceiveStandalone(bytes);
        Require(initial && !master.Enforced && ServerPolicy.Count == 0 && ServerPolicy.Send == null, "clean startup");
        // Fail after the refresh sender has been registered. Rust must return
        // through the callback, and no subsequent change can reuse the sender.
#if NWNANALOG_STANDALONE
        HotkeyServerLinkService.StartStandalone(log, (minor, body) => events.Add((minor, body)));
#endif
        bool rejected = false;
        try
        {
            HotkeyHandshakeService.AcceptStandalone((n, v) => announced.Add((n, v)),
                (_, _) => throw new InvalidOperationException("test callback detail"));
        }
        catch (InvalidOperationException error)
        {
            rejected = !error.ToString().Contains("test callback detail", StringComparison.Ordinal);
        }
#if NWNANALOG_STANDALONE
        finally { HotkeyServerLinkService.StopStandalone(); }
#endif
        Require(rejected && announced.Count >= 2, "announcement callback failure");
        announced.Clear();
        Capabilities.Refresh();
        Require(announced.Count == 0, "abandoned login sender");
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
        finally { Close(); }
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
        finally { Close(); }
        return "CX server link passed login, envelope, consent refusal, camera toggle, event, withdrawal and readmission checks.";
    }
}
