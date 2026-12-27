using System.Numerics;
using System.Runtime.InteropServices;
using CX.Services.Camera;
#if !NWNANALOG_STANDALONE
using CameraWindow = CX.Services.Camera.CameraService;
using DriveWindow = CX.Services.Camera.CameraDriveService;
#endif

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CxDriveBegin(int generation, uint player, int* fields, int count, int* reply, Vector3* facing)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            area.RequireDrivePlayer(player);
            if (fields == null || count != 13 || reply == null || facing == null)
                throw new InvalidDataException("Missing camera drive input.");
            var step = new DriveWindow.WindowDrive
            {
                Forward = fields[0], Back = fields[1], TurnLeft = fields[2], TurnRight = fields[3],
                StrafeLeft = fields[4], StrafeRight = fields[5], Walk = fields[6],
                CreatureType = fields[7], AiFlags = fields[8], DriveEnabled = fields[9],
                Changed = fields[10], ChaseSuppressed = fields[11], ChaseWasIdle = fields[12]
            };
            DriveWindow.BeforeStandalone(area.Camera, ref step);
            reply[0] = step.Forward; reply[1] = step.Back;
            reply[2] = step.TurnLeft; reply[3] = step.TurnRight;
            reply[4] = step.StrafeLeft; reply[5] = step.StrafeRight; reply[6] = step.Walk;
            reply[7] = step.Changed; reply[8] = step.Abort; reply[9] = step.Active;
            reply[10] = step.Tenths; reply[11] = step.ChaseSuppressed; reply[12] = step.ChaseWasIdle;
            reply[13] = unchecked((int)step.Ticket);
            *facing = step.Facing;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxDriveEnd(int generation, uint player, uint ticket, int sent, int* reply)
    {
        try
        {
            CurrentArea(generation, 0).RequireDrivePlayer(player);
            if (reply == null) throw new InvalidDataException("Missing drive result buffer.");
            var stats = DriveWindow.AfterStandalone(ticket, sent);
            reply[0] = stats.Live; reply[1] = stats.Why; reply[2] = stats.Held;
            reply[3] = stats.TurnAxis; reply[4] = stats.Tenths; reply[5] = stats.Sends;
            reply[6] = stats.Latches; reply[7] = stats.Aborts; reply[8] = CameraService.Mode;
            reply[9] = stats.ProbeOk; reply[10] = stats.NoForward;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void RequireDrivePlayer(uint player)
    {
        if (_followTarget.IsNull || _followPlayer != player || CameraWindow.StandaloneSolves == 0 ||
            CameraWindow.StandaloneInputs(Camera).Controlled != player)
            throw new InvalidOperationException("Stale drive player or camera.");
    }
}
