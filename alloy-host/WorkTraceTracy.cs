using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

// Optional, process-scoped Tracy client. The host never searches the working
// directory, PATH or the verified renderer binaries for a profiling DLL.
internal static class WorkTraceTracy
{
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate int StartFn();
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate long BeginFn([MarshalAs(UnmanagedType.LPWStr)] string op, int length, long id, long entity, long source);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void EndFn(long token);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    private delegate void PresentedFn();

    private static readonly BeginFn? _begin;
    private static readonly EndFn? _end;
    private static readonly PresentedFn? _presented;
    private static volatile bool _enabled;
    internal static bool Enabled => _enabled;

    static WorkTraceTracy()
    {
        try
        {
            if (!OperatingSystem.IsWindows() || Environment.GetEnvironmentVariable("NWNANALOG_WORK_TRACY") != "1")
                return;
            string? folder = Path.GetDirectoryName(typeof(WorkTraceTracy).Assembly.Location);
            if (string.IsNullOrEmpty(folder)) return;
            var bin = Directory.GetParent(folder)?.Parent;
            if (bin?.Name != "bin" || bin.Parent?.Name != "alloy-host" || bin.Parent.Parent?.Name != ".cache")
                return;
            string dll = Path.Combine(bin.Parent.FullName, "work-tracy", "NwnWorkTracy.dll");
            if (!NativeLibrary.TryLoad(dll, out var library)) return;

            // Resolve every entry before starting the SDK. A running client
            // stays loaded across area and session changes until process exit.
            T Export<T>(string name) where T : Delegate =>
                Marshal.GetDelegateForFunctionPointer<T>(NativeLibrary.GetExport(library, name));
            _begin = Export<BeginFn>("NwnWorkTracyBegin");
            _end = Export<EndFn>("NwnWorkTracyEnd");
            _presented = Export<PresentedFn>("NwnWorkTracyPresented");
            _enabled = Export<StartFn>("NwnWorkTracyStart")() == 1;
        }
        catch (Exception) { _enabled = false; }
    }

    internal static long Begin(string op, long id, long entity, long source)
    {
        if (!_enabled || string.IsNullOrEmpty(op)) return 0;
        try { return _begin!(op, op.Length, id, entity, source); }
        catch (Exception) { _enabled = false; return 0; }
    }

    internal static void End(long token)
    {
        if (token == 0) return;
        try { _end?.Invoke(token); }
        catch (Exception) { _enabled = false; }
    }

    internal static void Presented()
    {
        if (!_enabled) return;
        try { _presented!(); }
        catch (Exception) { _enabled = false; }
    }
}
