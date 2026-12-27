using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
using CX.Services.Hotkeys;
using CX.Services.Camera;
using CX.Services.Perf;
using CX.Ui;
#if NWNANALOG_STANDALONE
using CameraPolicy = CX.Services.Camera.PhotoMode;
#else
using CameraPolicy = CX.Services.Camera.FreeCam;
#endif

namespace NWNAnalog.AlloyHost;

// The wire belongs to the connection. A SceneDb and its camera can retire
// many times while the same server still holds settings on the client.
public static unsafe partial class LiveClient
{
    private static long _deviceConnection = -1;
#if !NWNANALOG_STANDALONE
    private static MouseLookService.FeedbackMinors? _feedbackMinors;
#endif
    private static int _announced, _received;

    private static object? DeviceReceipt() => !LiveArea.IsPrivateMenuTrial() ? null : new
    {
        connection = _deviceConnection,
        properties = _announced, received = _received, held = ServerPolicy.Count,
        readout = _checkReadout ? new { drawn = ReadoutDrawn(), bound = ServerPing.StandaloneBound,
            worker = ServerPing.StandaloneRunning, reply = ServerPing.LastMs >= 0 } : null,
        pingRetired = !ServerPing.StandaloneBound && !ServerPing.StandaloneRunning && ServerPing.LastMs < 0,
        enforced = CameraPolicy.Enabled.Enforced,
        enabled = CameraPolicy.Enabled.V,
        session = ServerPolicy.Session
    };
    private static readonly Queue<(string Kind, int Number, string Text)> DeviceEvents = [];

    private static void RequireDevice(long connection)
    {
        RequireOwner();
        if (connection < 0 || _deviceConnection != connection)
            throw new InvalidOperationException("CX device message outside the admitted session.");
    }

    internal static ServerNuiSession CreateServerNui(ExtenderLog log, ServerNuiProbe? probe = null) =>
        new(log, id => _chat?.NuiLabel(id)
            ?? throw new InvalidOperationException("No active NUI talk table."), static item =>
            _area?.NuiItemDisclosed(item, _chat) == true,
            static () => _chat ?? throw new InvalidOperationException("No active NUI item view."))
        { Probe = probe };

    [UnmanagedCallersOnly]
    public static int OpenDevice(long connection, byte* minors, int count, byte* peer)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || connection < 0 || _deviceConnection >= 0 || _config != null)
                throw new InvalidOperationException("Invalid CX server link admission.");
            var protocol = MouseProtocolInput.Read(minors, count);
            HotkeyServerLinkService.StartStandalone(_log!, (minor, text) =>
            {
                RequireDevice(connection);
                if (minor != ServerPolicy.EventMinor || text.Contains('\0'))
                    throw new InvalidOperationException("Invalid CX UI event.");
                DeviceEvents.Enqueue(("cx-ui-event", minor, text));
            });
#if NWNANALOG_STANDALONE
            MouseLookService.WindowFeedbackIds = protocol;
#else
            _feedbackMinors = protocol;
#endif
            _deviceConnection = connection;
            try
            {
                string endpoint = Text(peer);
                ServerPing.BindStandalone(endpoint);
                FpsOverlayService.VisibilityChanged();
                var probe = LiveArea.IsPrivateMenuTrial() && Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_NUI_CHECK") == "1"
                    ? new ServerNuiProbe() : null;
                if (probe != null) StartReadoutCheck(endpoint);
                SuspendDebug();
                _nui = CreateServerNui(_log!, probe);
                _nui.StartHeld(_log!);
                HotkeyHandshakeService.AcceptStandalone((name, value) =>
                {
                    RequireDevice(connection);
                    DeviceEvents.Enqueue(("cx-property", value, name));
                    ++_announced;
                }, (minor, text) =>
                {
                    RequireDevice(connection);
                    if (minor != HotkeyProtocol.AbuseContactMinor || text != HotkeyProtocol.AbuseContact)
                        throw new InvalidOperationException("Invalid CX announcement.");
                    DeviceEvents.Enqueue(("cx-contact", minor, text));
                });
                _log!.Info("CX device receiver attached to accepted character.");
            }
            catch { ReleaseDevice(); throw; }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ReceiveDevice(long connection, byte* bytes, int size)
    {
        try
        {
            RequireDevice(connection);
            int previous = CX.Services.NuiItems.ItemMenuPolicy.Menu.Gen;
            if (bytes == null || size < 3 || !HotkeyServerLinkService.ReceiveStandalone(new(bytes, size)))
                throw new InvalidOperationException("CX rejected the server device envelope.");
            _nui?.RetireMenuPress(previous);
            ++_received;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ReadDeviceEvent(long connection, nint context, delegate* unmanaged<nint, byte*, int, byte*, void> emit)
    {
        try
        {
            RequireDevice(connection);
            if (context == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
            if (DeviceEvents.TryDequeue(out var item))
                fixed (byte* kind = Encoding.ASCII.GetBytes(item.Kind + "\0"))
                fixed (byte* text = Encoding.ASCII.GetBytes(item.Text + "\0"))
                    emit(context, kind, item.Number, text);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void ReleaseDevice()
    {
        if (_deviceConnection < 0) return;
        // Stop capability refresh before releasing held settings, which can
        // themselves notify subscribers of a change.
        try
        {
            try { HotkeyHandshakeService.StopStandalone(); }
            finally
            {
                try
                {
                    try { SuspendDebug(); CloseConfig(); }
                    finally { _nui?.Dispose(); }
                }
                finally
                {
                    _nui = null;
                    HotkeyServerLinkService.StopStandalone();
                }
            }
        }
        finally
        {
#if NWNANALOG_STANDALONE
            MouseLookService.WindowFeedbackIds = null;
#else
            _feedbackMinors = null;
#endif
            _deviceConnection = -1;
            _received = _announced = 0;
            DeviceEvents.Clear();
            try { ServerPing.ReleaseStandalone(); }
            finally { EndReadoutCheck(); }
        }
        _log?.Info($"CX device receiver released. Remaining policy holds {ServerPolicy.Count}.");
    }

    [UnmanagedCallersOnly]
    public static int CloseDevice(long connection)
    {
        try { RequireDevice(connection); ReleaseDevice(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}
