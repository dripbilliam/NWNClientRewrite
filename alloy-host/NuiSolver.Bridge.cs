#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
using CX.Services.Nui;
using CX.Services.Perf;

namespace NWNAnalog.AlloyHost;

internal static unsafe class NuiSolverInput
{
    private const string Lib = NuklearContext.Library;

    [DllImport(Lib)] internal static extern int nwn_kiwi_inputs(nint* entries, nuint size);
    [DllImport(Lib)] private static extern nint cx_optimize_thunk(nuint before, nint after);
    [DllImport(Lib)] private static extern void cx_optimize_set_orig(nint orig);
    [DllImport("cxrs")] internal static extern byte cxrs_nui_index_attach(nint ctx, nint hooks, nint substitute,
        delegate* unmanaged[Cdecl]<byte*, nuint, void> notice);
    [DllImport("cxrs")] internal static extern byte cxrs_nui_index_detach(nint ctx);

    [DllImport(Lib)] private static extern void cx_kiwi_set_origs(nuint* originals);
    [DllImport(Lib)] private static extern int cx_kiwi_set_cbs(nuint add, nuint remove, nuint edit,
        nuint removeEdit, nuint suggest, nuint check);
    [DllImport("cxrs")] private static extern nint cxrs_nui_group_attach(nint ctx, nint hooks, nint destructor,
        nint* methods, nint* thunks, nuint* originals, delegate* unmanaged[Cdecl]<byte*, nuint, void> notice);
    [DllImport("cxrs")] internal static extern nint cxrs_nui_group_count(nint ctx);
    [DllImport("cxrs")] internal static extern byte cxrs_nui_group_detach(nint ctx);

    internal static nint BindGroup { get; private set; }

    private static void AttachGroups(nint ctx, HookService hooks, nint* entries)
    {
        nuint* originals = stackalloc nuint[5];
        new Span<nuint>(originals, 5).Clear();
        BindGroup = cxrs_nui_group_attach(ctx, hooks.RustHandle, entries[2], entries + 3, entries + 8,
            originals, &Report);
        // Even a partial install must give each prepared thunk its original.
        cx_kiwi_set_origs(originals);
        if (BindGroup == 0) throw new InvalidOperationException("CX refused the native Kiwi lifecycle.");
        var callbacks = RustHost.NuiFastSolverCallbacks();
        if (cx_kiwi_set_cbs(callbacks.AddCn, callbacks.RemCn, callbacks.AddEdit, callbacks.RemEdit,
                callbacks.Suggest, callbacks.PostCheck) == 0)
            throw new InvalidOperationException("CX refused the Kiwi exception frames.");
    }

    private static HookService? _hooks;
    private static nint _owner;
    private static ExtenderLog? _log;
    private static Exception? _noticeFailure;

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    internal static void Report(byte* message, nuint length)
    {
        try { Notice.Show(_log, Encoding.UTF8.GetString(message, checked((int)length))); }
        catch (Exception error) { _noticeFailure = error; }
    }

    internal static void CheckNotice()
    {
        if (_noticeFailure is not { } failure) return;
        _noticeFailure = null;
        throw new InvalidOperationException("NUI solver notice delivery failed.", failure);
    }

    internal static void Attach(nint ctx, ExtenderLog log)
    {
        if (_hooks != null || ctx == 0) throw new InvalidOperationException("Invalid NUI solver owner.");
        _ = (NuiKnobs.Enabled, NuiKnobs.Solve, NuiKnobs.SolveCheck);
        nint* entries = stackalloc nint[13];
        if (nwn_kiwi_inputs(entries, 13 * (nuint)sizeof(nint)) != 1 || entries[0] == 0 || entries[1] == 0)
            throw new InvalidDataException("Missing native Kiwi entry points.");
        var hooks = new HookService(log);
        bool attached = false;
        try
        {
            if (cxrs_nui_index_attach(ctx, hooks.RustHandle, entries[0], &Report) != 1)
                throw new InvalidOperationException("CX refused the NUI solver index.");
            attached = true;
            nint after = NuiLayoutErrorInput.Attach(ctx, hooks);
            nint thunk = cx_optimize_thunk(RustHost.NuiSolverBeforeOptimizePtr(), after);
            nint orig = hooks.InstallAt(entries[1], thunk, "KiwiOptimize");
            if (orig == 0 || orig == entries[1]) throw new InvalidOperationException("Missing Kiwi optimize hook.");
            cx_optimize_set_orig(orig);
            _log = log;
            if (EnginePerfKnobs.Enabled.Boot) AttachGroups(ctx, hooks, entries);
            if (RustHost.HooksCommit(hooks.RustHandle) != 0)
                throw new InvalidOperationException("CX could not install NUI solver hooks.");
        }
        catch
        {
            hooks.Dispose();
            if (attached) Release(ctx);
            throw;
        }
        _owner = ctx;
        _hooks = hooks;
    }

    internal static void Require(nint ctx)
    {
        if (_owner != ctx || _hooks == null) throw new InvalidOperationException("Stale NUI solver owner.");
    }

    internal static void RequireEmpty(nint ctx)
    {
        Require(ctx);
        if (BindGroup != 0 && cxrs_nui_group_count(ctx) != 0)
            throw new InvalidOperationException("A native Kiwi solver still owns this queue.");
    }

    internal static void Detach(nint ctx)
    {
        RequireEmpty(ctx);
        _hooks!.Dispose();
        Release(ctx);
        _owner = 0;
        _hooks = null;
    }

    private static void Release(nint ctx)
    {
        if (EnginePerfKnobs.Enabled.Boot)
        {
            cx_kiwi_set_cbs(0, 0, 0, 0, 0, 0);
            nuint* empty = stackalloc nuint[5];
            new Span<nuint>(empty, 5).Clear();
            cx_kiwi_set_origs(empty);
            if (BindGroup != 0 && cxrs_nui_group_detach(ctx) != 1)
                throw new InvalidOperationException("CX refused Kiwi lifecycle release.");
            BindGroup = 0;
        }
        cx_optimize_set_orig(0);
        cx_optimize_thunk(0, 0);
        NuiLayoutErrorInput.Detach(ctx);
        _log = null;
        _noticeFailure = null;
        if (cxrs_nui_index_detach(ctx) != 1) throw new InvalidOperationException("CX refused NUI solver release.");
    }
}
#endif
