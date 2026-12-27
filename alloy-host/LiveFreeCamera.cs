using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Camera;
#if !NWNANALOG_STANDALONE
using CameraWindow = CX.Services.Camera.CameraService;
#else
using FreeCam = CX.Services.Camera.PhotoMode;
#endif
using CX.Services.Chat;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static bool _flightTest;
#if NWNANALOG_STANDALONE
    private const string FlightCommand = "/photomode";

    internal static void ReleaseFlight()
    {
        PhotoWindow.StopStandalone(PhotoWindow.Camera);
        _flightTest = false;
    }
#else
    private const string FlightCommand = "/free enter";
    // Borrowed only by the current camera on the window thread. The callbacks
    // return the live game inputs and queue only the OS/UI actions requested by CX.
    private static FreeCameraService.WindowFree _flight;
    private static int _flightHud = -1;
    private static bool _flightWarp, _flightCapture;
    private static int _flightX, _flightY;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static byte ReadFlight(FreeCameraService.WindowFree* input)
    {
        if (input == null || _flight.Camera == 0) return 0;
        *input = _flight;
        return 1;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void FlightHud(int visible)
    {
        _flight.HudVisible = visible;
        _flightHud = visible;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void FlightWarp(int x, int y)
    {
        _flightCapture = false;
        _flightWarp = true;
        _flightX = x;
        _flightY = y;
    }

    internal static void ReleaseFlight()
    {
        if (_flight.Camera == 0) return;
        try { FreeCameraService.StopStandalone(); }
        finally
        {
            _flight = default;
            _flightCapture = _flightTest = false;
        }
    }

#endif

    [UnmanagedCallersOnly]
    public static int CxFreeWindow(int generation, uint player, int* values, int count, Vector3* position,
        double maximum, int* reply, float* state)
    {
        try
        {
            var area = CurrentArea(generation, 0);
#if NWNANALOG_STANDALONE
            if (values == null || count < 1 || reply == null || state == null || (uint)values[0] > 9 ||
                (values[0] is 6 or 8 or 9 ? count != 1 : count < 21 || position == null))
                throw new ArgumentException("Missing CX Photo Mode input.");
            bool consumed = false;
            PhotoInput.Event ev = default;
            // A retired player's late poll or close must not consume the current
            // player's restore, release its camera or take its HUD transition.
            if (!PhotoWindow.Camera.IsNull && !PhotoWindow.Matches(area.Camera, player))
            {
                reply[6] = -1;
                return 0;
            }
            if (values[0] == 8)
            {
                ev = PhotoWindow.Close(area.Camera, player);
                _flightTest = false;
            }
            else if (_interact?.Active is { MouseActive: true, MouseTargetBound: true } owner &&
                owner.Generation == generation && owner.Player == player)
            {
                if (count != 1 || !PhotoWindow.Camera.IsNull)
                {
                    if (count != 1) area.RequireDrivePlayer(player);
                    bool entering = PhotoWindow.Camera.IsNull;
                    consumed = PhotoInput.Deliver(area.Camera, player, owner.Keys, new(values, count),
                        count == 1 ? default : *position, (float)maximum, out ev);
                    if (entering) _flightTest = LiveArea.IsPrivateMenuTrial();
                }
            }
            reply[6] = PhotoWindow.TakeHud(); reply[7] = ev.Captured;
            reply[8] = ev.Warp; reply[9] = ev.WarpX; reply[10] = ev.WarpY;
#else
            if (values == null || count is not (1 or 26) || reply == null || state == null)
                throw new ArgumentException("Missing CX free camera window data.");
            int kind = values[0];
            if (count == 1 ? kind is not (6 or 8 or 9) : kind is < 0 or > 7)
                throw new ArgumentException("Invalid CX free camera event.");
            if (kind == 8) ReleaseFlight();
            bool consumed = false;
            if (count == 26)
            {
                area.RequireDrivePlayer(player);
                if (position == null || !float.IsFinite(position->LengthSquared()) ||
                    !float.IsFinite((float)maximum) || values[7] <= 0 || values[8] <= 0 ||
                    (uint)(values[2] | values[9] | values[10] | values[12] | values[13]) > 1)
                    throw new ArgumentException("Invalid standalone free camera state.");
                if (_interact?.Active is { MouseActive: true } owner &&
                    owner.Generation == generation && owner.Player == player)
                {
                    bool entering = _flight.Camera == 0;
                    ref var world = ref CameraWindow.StandaloneInputs(area.Camera);
                    _flight = new()
                    {
                        Camera = world.WorldCamera, CreatureType = world.CreatureType, Position = *position,
                        Combat = values[12], ServerMax = (float)maximum, HudVisible = values[13],
                        Forward = values[14], Back = values[15], TurnLeft = values[16], TurnRight = values[17],
                        StrafeLeft = values[18], StrafeRight = values[19]
                    };
                    if (entering)
                    {
                        _flightTest = LiveArea.IsPrivateMenuTrial();
                        try { FreeCameraService.StartStandalone(&ReadFlight, &FlightHud, &FlightWarp, new(values + 20, 6)); }
                        catch { _flight = default; throw; }
                    }
                }
                else ReleaseFlight();
            }
            if (_flight.Camera != 0 && kind is >= 1 and <= 7)
            {
                var ev = new MouseLookService.WindowInput { Kind = kind };
                if (count == 26)
                {
                    ev.Code = values[1]; ev.Repeat = values[2];
                    ev.X = values[3]; ev.Y = values[4]; ev.Dx = values[5]; ev.Dy = values[6];
                    ev.Width = values[7]; ev.Height = values[8]; ev.Focused = values[9]; ev.GuiHit = values[10];
                }
                consumed = FreeCameraService.Window(ref ev, count == 26 ? values[11] : 0);
                _flightCapture = ev.Captured != 0;
            }
            reply[6] = _flightHud; reply[7] = _flightCapture ? 1 : 0;
            reply[8] = _flightWarp ? 1 : 0; reply[9] = _flightX; reply[10] = _flightY;
            _flightHud = -1;
            _flightWarp = false;
#endif
            var s = RustHost.FreeCamStats();
            reply[0] = consumed ? 1 : 0;
            reply[1] = s.Armed; reply[2] = s.Active; reply[3] = s.Leashed;
            reply[4] = s.Entries; reply[5] = s.LeashHits;
            reply[11] = _flightTest && s.Armed != 0 && CommandRegistry.Global.Knows(FlightCommand) &&
                (!ChatService.IsTyping || ChatService.Edit.Text == FlightCommand) ? 1 : 0;
#if NWNANALOG_STANDALONE
            if (PhotoPanel.WindowTyping) reply[11] |= 2;
            if (RustHost.PhotoPanelShown || s.Active != 0 && CX.Ui.UiHost.HasPointerGrab) reply[11] |= 4;
#endif
            state[0] = s.PosX; state[1] = s.PosY; state[2] = s.PosZ;
            state[3] = s.Yaw; state[4] = s.Pitch; state[5] = s.Roll;
            state[6] = s.Fov; state[7] = s.LeashR;
            state[8] = FreeCam.Speed.V; state[9] = FreeCam.Leash.V;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
