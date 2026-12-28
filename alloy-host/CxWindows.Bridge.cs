#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;

namespace CX.Services.Nui;

// A real bound Nuklear context owns one CX document session. Server window
// serials identify documents. None of these values are game object pointers.
internal static unsafe partial class CxWindows
{
    // Rust calls back only on the calling thread. Keep the first exception until
    // it has returned, and release the borrowed delegates even on a failed tick.
    [ThreadStatic] private static bool _calling;
    [ThreadStatic] private static Exception? _failure;
    [ThreadStatic] private static Action<string>? _bind;
    [ThreadStatic] private static Action<string, string, string, string>? _refuse;

    private readonly ref struct Invocation
    {
        internal Invocation(nint ctx, nint? owner = null)
        {
            if (ctx == 0) throw new ArgumentOutOfRangeException(nameof(ctx));
            if (owner.HasValue && owner.Value <= 0) throw new ArgumentOutOfRangeException(nameof(owner));
            if (_calling) throw new InvalidOperationException("Recursive CxWindows call.");
            _calling = true;
        }

        public void Dispose()
        {
            Exception? failure = _failure;
            _bind = null;
            _refuse = null;
            _failure = null;
            _calling = false;
            if (failure != null) ExceptionDispatchInfo.Throw(failure);
        }
    }

    internal static void StartStandalone(nint ctx)
    {
        using var invocation = new Invocation(ctx);
        _ = (NuiKnobs.Enabled, NuiKnobs.CxJson);
        if (!CX.Alloy.NuiFlush.OwnsStandalone(ctx))
            throw new InvalidOperationException("Missing native server window context.");
        if (!RustHost.NuiCxStandaloneStart(ctx,
                (nint)(delegate* unmanaged[Cdecl]<byte*, nuint, byte*, nuint, byte>)&OnPolicySet))
            throw new InvalidOperationException("CxWindows could not acquire the standalone session.");
    }

    internal static void StopStandalone(nint ctx)
    {
        using var invocation = new Invocation(ctx);
        if (!RustHost.NuiCxStandaloneStop(ctx))
            throw new InvalidOperationException("CxWindows could not release the standalone session.");
    }

    internal static int OpenStandalone(nint ctx, nint owner, string id, string json)
    {
        using var invocation = new Invocation(ctx, owner);
        int kind = RustHost.NuiCxStandaloneOpen(ctx, owner, id, json);
        if (kind is < 0 or > 2) throw new InvalidOperationException("CxWindows refused window admission.");
        return kind;
    }

    internal static void CloseStandalone(nint ctx, nint owner)
    {
        using var invocation = new Invocation(ctx, owner);
        if (!RustHost.NuiCxStandaloneClose(ctx, owner))
            throw new InvalidOperationException("CxWindows refused window release.");
    }

    internal static byte TickStandalone(nint ctx, nint owner, IReadOnlyList<(string Name, string Json)> updates,
        Action<string> bind, Action<string, string, string, string> refuse, byte closed = 0)
    {
        ArgumentNullException.ThrowIfNull(updates);
        ArgumentNullException.ThrowIfNull(bind);
        ArgumentNullException.ThrowIfNull(refuse);
        using var invocation = new Invocation(ctx, owner);
        _bind = bind;
        _refuse = refuse;
        if (!RustHost.NuiCxStandaloneTick(ctx, owner, updates,
                (nint)(delegate* unmanaged[Cdecl]<byte*, nuint, void>)&OnBind,
                (nint)(delegate* unmanaged[Cdecl]<byte*, nuint, byte*, nuint, byte*, nuint, byte*, nuint, void>)&OnRefusal, ref closed))
            throw new InvalidOperationException("CxWindows refused the window tick.");
        return closed;
    }

    private static string Read(byte* p, nuint len)
        => len == 0 ? "" : Encoding.UTF8.GetString(p, checked((int)len));

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnBind(byte* name, nuint len)
    {
        if (_failure != null || _bind == null) return;
        try { _bind(Read(name, len)); }
        catch (Exception ex) { _failure ??= ex; }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void OnRefusal(byte* kind, nuint kl, byte* key, nuint len,
        byte* value, nuint vl, byte* reason, nuint rl)
    {
        if (_failure != null || _refuse == null) return;
        try { _refuse(Read(kind, kl), Read(key, len), Read(value, vl), Read(reason, rl)); }
        catch (Exception ex) { _failure ??= ex; }
    }
}
#endif