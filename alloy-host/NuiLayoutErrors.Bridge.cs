#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using CX.Framework;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

// The JSON fields and native Kiwi boxes have the same order for exactly
// one synchronous solve. CX asks for them only when a rule fails.
internal static unsafe class NuiLayoutErrorInput
{
    [DllImport(NuklearContext.Library)]
    private static extern int nwn_kiwi_error_inputs(out nint createRow, out nint readGroup);
    [DllImport("cxrs")]
    private static extern nint cxrs_nui_error_attach(nint ctx, nint hooks, nint createRow, nint readGroup,
        delegate* unmanaged[Cdecl]<nint, int, byte, byte*, nuint, nuint> json,
        delegate* unmanaged[Cdecl]<nint, byte*, byte*, void> handle,
        delegate* unmanaged[Cdecl]<byte*, nuint, void> notice);
    [DllImport("cxrs")] internal static extern byte cxrs_nui_error_detach(nint ctx);

    private static nint _owner;
    private static nint _handler;
    [ThreadStatic] private static nint _window;
    [ThreadStatic] private static JsonElement _parent;
    [ThreadStatic] private static JsonElement[]? _children;
    [ThreadStatic] private static Exception? _failure;

    internal sealed class WindowError(string tag, string message) : Exception(message)
    {
        internal string Tag { get; } = tag;
    }

    internal static nint Attach(nint ctx, HookService hooks)
    {
        _ = (NuiKnobs.Enabled, NuiKnobs.Explain);
        nint after = (nint)RustHost.NuiLayoutErrorsAfterOptimizePtr();
        if (ctx == 0 || _owner != 0 || after == 0 || nwn_kiwi_error_inputs(out var create, out var group) != 1)
            throw new InvalidOperationException("Invalid Kiwi layout error inputs.");
        _handler = cxrs_nui_error_attach(ctx, hooks.RustHandle, create, group, &Read, &Handle, &NuiSolverInput.Report);
        if (_handler == 0) throw new InvalidOperationException("CX refused layout error registration.");
        _owner = ctx;
        return after;
    }

    internal static void Detach(nint ctx)
    {
        if (_owner == 0) return;
        if (_owner != ctx || _window != 0 || cxrs_nui_error_detach(ctx) != 1)
            throw new InvalidOperationException("CX refused layout error release.");
        _handler = _owner = 0;
    }

    internal static nint Enter(nint ctx, nint window, JsonElement parent, JsonElement[] children)
    {
        if (_owner != ctx || _handler == 0 || _window != 0 || window == 0)
            throw new InvalidOperationException("Missing or busy layout owner.");
        _window = window;
        _parent = parent;
        _children = children;
        return _handler;
    }

    internal static Exception? Leave()
    {
        var result = _failure;
        _failure = null;
        _children = null;
        _parent = default;
        _window = 0;
        return result;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static nuint Read(nint window, int child, byte field, byte* destination, nuint capacity)
    {
        try
        {
            if (_children == null || (window != 0 && window != _window) || child < -1 ||
                child >= _children.Length || field > 1 || destination == null)
                throw new InvalidOperationException("Stale layout field request.");
            var item = child == -1 ? _parent : _children[child];
            if (!item.TryGetProperty(field == 0 ? "id" : "type", out var value) ||
                value.ValueKind != JsonValueKind.String) return 0;
            var bytes = Encoding.UTF8.GetBytes(value.GetString()!);
            int count = Math.Min(bytes.Length, checked((int)capacity));
            bytes.AsSpan(0, count).CopyTo(new Span<byte>(destination, count));
            return (nuint)count;
        }
        catch (Exception error) { _failure ??= error; return 0; }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    private static void Handle(nint window, byte* tag, byte* message)
    {
        try
        {
            if (_children == null || window != _window || tag == null || message == null)
                throw new InvalidOperationException("Unexpected window error callback.");
            // CX owns both buffers only until this callback returns.
            _failure ??= new WindowError(Marshal.PtrToStringUTF8((nint)tag)!, Marshal.PtrToStringUTF8((nint)message)!);
        }
        catch (Exception error) { _failure ??= error; }
    }
}
#endif
