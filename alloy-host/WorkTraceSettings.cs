using CX.Framework;
using System.Globalization;
using System.Runtime.InteropServices;

namespace NWNAnalog.AlloyHost;

internal static class WorkTraceSettings
{
    private static Knob<int>? _mode, _threshold;
    private static Knob<string>? _entity;
    private static string? _folder;

    internal static void Register(string logs, bool interactive)
    {
        _folder = interactive ? logs : null;
        if (_mode != null) return;
        var group = KnobGroup.Declare("worktrace", "General", "Performance", order: 109, title: "Work diagnostics");
        _mode = group.Dropdown<int>("mode", "Work capture", [0, 1, 2, 3, 4, 5, 6], 0,
            ["Off", "Counters", "Timing", "Entity", "Full", "Hitches", "Benchmark"],
            help: "Live world diagnostics in host-data/logs. Full tracing can slow play. Switch off to finish the file.");
        _entity = group.Text("entity", "Entity ID", "", help: "For Entity mode, enter a decimal ID or 0x hex ID. Includes causes and affected objects.");
        _threshold = group.Slider("threshold", "Hitch threshold", 10, 100, 1, 20, " ms",
            help: "Hitches saves a rolling window around long frames and sudden work spikes.");
    }

    internal static void Tick(int generation)
    {
        if (_folder == null) return;
        var mode = (WorkTrace.Mode)(_mode?.V ?? 0);
        if (mode == WorkTrace.Mode.Off && !WorkTrace.Configured) return;
        long entity = -1;
        if (mode == WorkTrace.Mode.Entity)
        {
            var id = _entity!.V.AsSpan().Trim();
            bool hex = id.StartsWith("0x", StringComparison.OrdinalIgnoreCase);
            if (!uint.TryParse(hex ? id[2..] : id, hex ? NumberStyles.HexNumber : NumberStyles.None,
                CultureInfo.InvariantCulture, out var selected)) mode = WorkTrace.Mode.Off;
            else entity = selected;
        }
        WorkTrace.Configure(_folder, new(mode, entity, _threshold!.V), generation);
    }
}

public static unsafe partial class LiveClient
{
    // The bridge also uses these markers while handling a rig callback. No engine re-entry.
    [UnmanagedCallersOnly]
    public static long WorkMarker(int action, byte* op, long entity, long life, long source, long sourceLife,
        byte* resource, byte* site, byte* result, long bytes, long token)
    {
        static string? Read(byte* p) => p == null || *p == 0 ? null : Marshal.PtrToStringUTF8((nint)p);
        try
        {
            if (action == 0)
            {
                WorkTraceSettings.Tick(entity < 0 ? -1 : _area?.Generation ?? -1);
                return WorkTrace.Detailed ? 1 : 0;
            }
            if (!WorkTrace.Detailed) return 0;
            if (action == 4) return WorkTrace.CurrentId;
            if (action == 2) { WorkTrace.End(token, Read(result), bytes); return 0; }
            var name = Read(op);
            if (name == null) return 0;
            if (action == 1 || action == 6)
                return WorkTrace.Begin(action == 6 ? "bridge." + name : name, entity, life, source, sourceLife, Read(resource),
                    bytes: bytes, parent: token, file: Read(site) ?? "alloy.cpp", line: 0).Id;
            if (action == 3)
                WorkTrace.Event(name, entity, life, source, sourceLife, Read(resource), Read(result), bytes,
                    parent: token, file: Read(site) ?? "gdscript", line: 0);
        }
        catch (Exception error) { Console.Error.WriteLine($"Work marker skipped: {error.Message}"); }
        return 0;
    }
}
