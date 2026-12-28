#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CxDrivePermitted(int kind, int flags, int enabled, int* result)
    {
        try
        {
            if (result == null) throw new InvalidDataException("Missing drive permission result.");
            *result = DriveWindow.Permitted(kind, flags, enabled) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxDriveWire(Vector3* orientation, int* tenths, Vector2* facing)
    {
        try
        {
            if (orientation == null || tenths == null || facing == null)
                throw new InvalidDataException("Missing drive wire inputs.");
            *tenths = DriveWindow.WireBearing(*orientation, out *facing);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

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

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_drive_permitted(byte kind, short flags, int enabled);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_drive_wire_direction(int tenths, out Vector2 direction);

    internal static bool Permitted(int kind, int flags, int enabled)
    {
        if ((uint)kind > byte.MaxValue || flags is < short.MinValue or > ushort.MaxValue ||
            (uint)enabled > 1)
            throw new InvalidDataException("Invalid drive permission inputs.");
        return cxrs_drive_permitted((byte)kind, unchecked((short)flags), enabled) != 0;
    }

    // The ordinary sender uses the creature's ground orientation in world
    // coordinates (+X right, +Y forward). Active steering supplies both values.
    internal static int WireBearing(Vector3 orientation, out Vector2 direction)
    {
        if (!float.IsFinite(orientation.X) || !float.IsFinite(orientation.Y))
            throw new InvalidDataException("Invalid drive orientation.");
        int tenths = RustHost.CameraDriveTenths(RustHost.CameraDriveHeading(
            1, 0, orientation.Y, orientation.X));
        if (cxrs_drive_wire_direction(tenths, out direction) != 1)
            throw new InvalidOperationException("CX refused the drive bearing.");
        return tenths;
    }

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