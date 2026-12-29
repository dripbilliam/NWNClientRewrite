using System.Numerics;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.Upgrade;

// The same decoded DensePerf exit as the installed Interact check, with the
// indexed world polygon from the transition producer. No highlight or pick.
internal sealed unsafe class TriggerAdmissionCheck
{
    private readonly uint _id;
    private readonly DbTriggers.Entry _entry;
    private readonly long _version;

    internal static TriggerAdmissionCheck? Begin(DbId scene, DbId gui, bool second)
        => Environment.GetEnvironmentVariable("NWNANALOG_CHECK_PRISMS") is { Length: > 0 } path
            ? new TriggerAdmissionCheck(scene, gui, path, second ? "dense_b" : "dense_a")
            : null;

    private TriggerAdmissionCheck(DbId scene, DbId gui, string path, string area)
    {
        using var data = JsonDocument.Parse(File.ReadAllBytes(path));
        var input = data.RootElement.GetProperty(area);
        _id = input.GetProperty("initial")[0].GetUInt32();
        var polygon = input.GetProperty("prism");
        var points = polygon.GetProperty("points").EnumerateArray()
            .Select(p => new Vector3(p[0].GetSingle(), p[1].GetSingle(), p[2].GetSingle())).ToArray();
        var order = polygon.GetProperty("indices").EnumerateArray().Select(i => i.GetInt32()).ToArray();
        _version = DbTriggers.Version;
        if (DbTriggers.Count != 0 || _id <= int.MaxValue || points.Length != 4 || order.Length != 6 ||
            DbTriggers.AddStandalone(default, _id, points, order) ||
            DbTriggers.AddStandalone(gui, _id, points, order) ||
            DbTriggers.AddStandalone(scene, 0, points, order) ||
            DbTriggers.AddStandalone(scene, _id, points, []) ||
            DbTriggers.AddStandalone(scene, _id, points, [0, 1, 2, 0]) ||
            DbTriggers.AddStandalone(scene, _id, points, [0, 1, -1]) ||
            DbTriggers.AddStandalone(scene, _id, points, [0, 1, 2, 0, 2, 4]) ||
            DbTriggers.Version != _version || DbTriggers.Count != 0)
            throw new InvalidDataException("Invalid transition input mutated CX.");

        DbTriggers.Entry Admit()
        {
            if (!DbTriggers.AddStandalone(scene, _id, points, order) || DbTriggers.Count != 1)
                throw new InvalidDataException("CX refused an installed exit.");
            var e = DbTriggers.At(0);
            if (e.Scene != scene || e.Payload != _id || e.Ptr == 0 || e.Highlighted ||
                !e.Outline.SequenceEqual(points) || e.Tris.Length != order.Length ||
                e.Min != new Vector3(48, 19, .05f) || e.Max != new Vector3(52, 21, .05f))
                throw new InvalidDataException("CX lost the exit identity or bounds.");
            for (int i = 0; i < order.Length; ++i)
                if (e.Tris[i] != points[order[i]]) throw new InvalidDataException("Wrong CX trigger face.");
            return e;
        }

        var first = Admit();
        if (DbTriggers.AddStandalone(scene, _id, points, order) || DbTriggers.RemoveStandalone(gui, _id) ||
            DbTriggers.Version != _version + 1 || DbTriggers.Count != 1 || DbTriggers.At(0) != first ||
            !DbTriggers.RemoveStandalone(scene, _id) || DbTriggers.RemoveStandalone(scene, _id))
            throw new InvalidDataException("Duplicate or foreign trigger ownership.");
        Retired(first, _version + 2);
        _entry = Admit();
        Array.Clear(points);
        Array.Clear(order);
    }

    internal void BeforeRevoke()
    {
        fixed (Vector3* address = _entry.Outline)
            if (DbTriggers.Count != 1 || DbTriggers.At(0) != _entry || DbTriggers.Version != _version + 3 ||
                _entry.Ptr != (nint)address || _entry.Outline[0] == default || _entry.Tris[0] == default)
                throw new InvalidDataException("CX retained borrowed trigger inputs or lost the native key.");
    }

    private static void Retired(DbTriggers.Entry entry, long version)
    {
        if (DbTriggers.Count != 0 || DbTriggers.Version != version || RustHost.P17DbTriggerRemove(entry.Ptr))
            throw new InvalidDataException("A managed or Rust trigger survived removal.");
        GC.KeepAlive(entry);
    }

    internal void Released()
    {
        Retired(_entry, _version + 4);
        if (DbTriggers.RemoveStandalone(_entry.Scene, _id))
            throw new InvalidDataException("Removed a trigger from a revoked world.");
        Console.WriteLine($"CX trigger id={_id} outline=4 faces=2 rejected=7 duplicate=quiet readd=owned revoke=clean rust=clean");
    }
}
