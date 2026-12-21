using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
using CX.Services.Hotkeys;

namespace NWNAnalog.AlloyHost;

// The wire belongs to the connection. A SceneDb and its camera can retire
// many times while the same server still holds settings on the client.
public static unsafe partial class LiveClient
{
    private static long _deviceConnection = -1;
    private static readonly Queue<(byte Minor, string Text)> DeviceEvents = [];

    private static void RequireDevice(long connection)
    {
        RequireOwner();
        if (connection < 0 || _deviceConnection != connection)
            throw new InvalidOperationException("CX device message outside the admitted session.");
    }

    [UnmanagedCallersOnly]
    public static int OpenDevice(long connection)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || connection < 0 || _deviceConnection >= 0)
                throw new InvalidOperationException("Invalid CX server link admission.");
            HotkeyServerLinkService.StartStandalone(_log!, (minor, text) =>
            {
                RequireDevice(connection);
                if (minor != ServerPolicy.EventMinor || text.Contains('\0'))
                    throw new InvalidOperationException("Invalid CX UI event.");
                DeviceEvents.Enqueue((minor, text));
            });
            _deviceConnection = connection;
            _log!.Info("CX device receiver attached to accepted character.");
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
            if (bytes == null || size < 3 || !HotkeyServerLinkService.ReceiveStandalone(new(bytes, size)))
                throw new InvalidOperationException("CX rejected the server device envelope.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ReadDeviceEvent(long connection, nint context, delegate* unmanaged<nint, int, byte*, void> emit)
    {
        try
        {
            RequireDevice(connection);
            if (context == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
            if (DeviceEvents.TryDequeue(out var item))
                fixed (byte* text = Encoding.ASCII.GetBytes(item.Text + "\0"))
                    emit(context, item.Minor, text);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void ReleaseDevice()
    {
        if (_deviceConnection < 0) return;
        try { HotkeyServerLinkService.StopStandalone(); }
        finally
        {
            _deviceConnection = -1;
            DeviceEvents.Clear();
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
