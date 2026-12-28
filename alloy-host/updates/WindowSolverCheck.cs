using CX.Framework;
using CX.Services.Nui;
using CX.Services.Perf;
using NWNAnalog.AlloyHost;
using System.Runtime.InteropServices;

namespace NWNAnalog.Upgrade;

internal static unsafe class WindowSolverCheck
{
    [DllImport(NuklearContext.Library)]
    private static extern int nwn_kiwi_inputs(nint* entries, nuint size);

    internal static void Trial(ExtenderLog log)
    {
        _ = (NuiKnobs.Enabled, NuiKnobs.Solve, NuiKnobs.SolveCheck);
        using var hooks = new HookService(log);
        nint* entries = stackalloc nint[13];
        nuint* origs = stackalloc nuint[5];
        if (nwn_kiwi_inputs(entries, 13 * (nuint)sizeof(nint)) != 1 ||
            new ReadOnlySpan<nint>(entries, 13).ToArray().Where(p => p != 0).Distinct().Count() != 13)
            throw new InvalidDataException("Missing Kiwi methods or exception frames.");
        bool indexed = RustHost.NuiSolverInit(hooks, 0);
        bool fast = RustHost.NuiFastSolverInit(hooks, 0, (nuint*)(entries + 8), origs);
        var callbacks = RustHost.NuiFastSolverCallbacks();
        int bound = new ReadOnlySpan<nuint>(origs, 5).ToArray().Count(p => p != 0);
        Console.WriteLine($"CX solver trial boot={EnginePerfKnobs.Enabled.Boot} solve={NuiKnobs.Solve.V} kiwi=8 thunks=5 indexed={indexed} fast={fast} originals={bound} callbacks={callbacks.Suggest != 0} active={RustHost.NuiFastSolverStatus().Active}");
        if (indexed || fast || bound != 0) throw new InvalidDataException("Review the newly available solver registrations.");
    }
}
