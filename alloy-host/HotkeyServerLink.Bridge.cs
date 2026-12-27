#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;

namespace CX.Services.Hotkeys;

// One device receiver per accepted character. Area and UI changes borrow it.
public sealed unsafe partial class HotkeyServerLinkService
{
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_server_link_open(
        delegate* unmanaged[Cdecl]<byte*, nuint, void> token,
        delegate* unmanaged[Cdecl]<int*, nuint, void> arm,
        delegate* unmanaged[Cdecl]<byte*, nuint, void> policy);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern int cxrs_server_link_receive(byte* bytes, nuint size);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern void cxrs_server_link_close();

    private sealed class Receiver
    {
        internal readonly int Thread = Environment.CurrentManagedThreadId;
        internal readonly ExtenderLog? PreviousLog = ServerPolicy.Log;
        internal bool Busy, Failed;
    }

    private static readonly Lazy<bool> PolicyCommand = new(RegisterPolicy);
    private static Receiver? _receiver;
    private static bool _closedBeforeDeparture;

    // A connection can span several areas. If it closed first, its own
    // release already cleared policy for the module that is now retiring.
    internal static bool OwnsPolicyAtDeparture()
    {
        bool owned = _receiver != null || _closedBeforeDeparture;
        _closedBeforeDeparture = false;
        return owned;
    }

    internal static void StartStandalone(ExtenderLog log, Action<byte, string> send)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(send);
        if (_receiver != null || ServerPolicy.Send != null)
            throw new InvalidOperationException("CX server link is already bound.");
        var current = new Receiver();
        ServerPolicy.OnClear(HotkeyConsent.Reset);
        if (!PolicyCommand.Value) throw new InvalidOperationException("CX could not register /policy.");
        if (cxrs_server_link_open(&OnPresentToken, &OnArmSet, &OnPolicyApply) != 1)
            throw new InvalidOperationException("CX rejected the device receiver.");
        _log = ServerPolicy.Log = log;
        ServerPolicy.Send = send;
        _receiver = current;
    }

    // A callback cannot unwind through the Rust dispatcher. Leave policy
    // refusals to OnPolicyApply's own containment and report other failures
    // at the managed boundary without putting server payloads in exceptions.
    private static bool FailReceiver()
    {
        if (_receiver is { } current) current.Failed = true;
        return true;
    }

    private static Receiver RequireReceiver()
    {
        if (_receiver is not { } current || current.Thread != Environment.CurrentManagedThreadId || current.Busy)
            throw new InvalidOperationException("CX device access outside the connection owner.");
        return current;
    }

    internal static void Announce(Action accept)
    {
        var current = RequireReceiver();
        if (current.Failed) throw new InvalidOperationException("CX device receiver failed.");
        current.Busy = true;
        try { accept(); }
        finally { current.Busy = false; }
    }

    internal static bool ReceiveStandalone(ReadOnlySpan<byte> bytes)
    {
        var current = RequireReceiver();
        if (current.Failed) throw new InvalidOperationException("CX device receiver failed.");
        current.Busy = true;
        try
        {
            fixed (byte* data = bytes)
            {
                int result = cxrs_server_link_receive(data, (nuint)bytes.Length);
                if (result < 0 || current.Failed)
                    throw new InvalidOperationException("CX device dispatch failed.");
                return result == 1;
            }
        }
        finally { current.Busy = false; }
    }

    internal static void StopStandalone()
    {
        if (_receiver == null) return;
        var current = RequireReceiver();
        current.Busy = true;
        _closedBeforeDeparture = GameGate.InModule;
        ServerPolicy.Send = null;
        try
        {
            cxrs_server_link_close();
            HotkeyStore.BeginSession();
        }
        finally
        {
            try { ServerPolicy.Clear(); }
            finally
            {
                ServerPolicy.Log = current.PreviousLog;
                _log = null;
                _receiver = null;
            }
        }
    }
}
#endif