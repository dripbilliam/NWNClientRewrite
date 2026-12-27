#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// CX borrows these slots until the client's existing sender returns its receipt.
internal static class DriveWindow
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct WindowDrive
    {
        internal int Forward, Back, TurnLeft, TurnRight, StrafeLeft, StrafeRight, Walk;
        internal int CreatureType, AiFlags, DriveEnabled;
        internal uint Camera;
        internal Quaternion Rotation;
        internal int Changed, ChaseSuppressed, ChaseWasIdle;
        internal int Active, Abort, Why, TurnAxis, Tenths;
        internal Vector3 Facing;
        internal uint Ticket;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_drive_start(uint camera);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_drive_stop(uint camera);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_drive_before(ref WindowDrive step);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_drive_after(uint ticket, int sent);

    private static DbId _camera;

    internal static unsafe void StartStandalone(DbId camera)
    {
        ref var world = ref CameraWindow.StandaloneInputs(camera);
        if (!_camera.IsNull || world.WorldCamera != camera.Value || sizeof(WindowDrive) != 108 ||
            cxrs_drive_start(camera.Value) != 1)
            throw new InvalidOperationException("CX refused camera drive startup.");
        _camera = camera;
    }

    internal static void StopStandalone(DbId camera)
    {
        if (_camera.IsNull) return;
        if (_camera != camera || cxrs_drive_stop(camera.Value) != 1)
            throw new InvalidOperationException("CX refused camera drive release.");
        _camera = default;
    }

    internal static void BeforeStandalone(DbId camera, ref WindowDrive step)
    {
        ref var world = ref CameraWindow.StandaloneInputs(camera);
        if (_camera != camera || world.WorldCamera != camera.Value || CameraWindow.StandaloneSolves == 0)
            throw new InvalidOperationException("Missing active CX camera for drive.");
        step.Camera = camera.Value;
        step.Rotation = DbCamera.RotOf(camera);
        if (cxrs_drive_before(ref step) != 1)
            throw new InvalidOperationException("CX rejected drive input.");
        world.ChaseSuppressed = step.ChaseSuppressed;
        world.ChaseWasIdle = step.ChaseWasIdle;
    }

    internal static RustCameraDriveStats AfterStandalone(uint ticket, int sent)
    {
        if (cxrs_drive_after(ticket, sent) != 1)
            throw new InvalidOperationException("CX rejected stale drive result.");
        return RustHost.CameraDriveStats();
    }
}
#endif