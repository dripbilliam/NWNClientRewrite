using System.Numerics;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.Upgrade;

// The same decoded DensePerf exit as the installed Interact check, with the
// indexed world polygon and signed height from the transition producer.
internal sealed unsafe class TriggerAdmissionCheck
{
    private readonly uint _id;
    private readonly DbTriggers.Entry _entry;
    private readonly long _version;
    private readonly TriggerParamsCheck _params;

    internal static TriggerAdmissionCheck? Begin(DbId scene, DbId gui, bool second)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_CHECK_PRISMS") is not { Length: > 0 } path) return null;
        try { return new TriggerAdmissionCheck(scene, gui, path, second ? "dense_b" : "dense_a"); }
        catch (Exception error)
        {
            // Preserve the trigger failure if unwinding an unfinished world also fails.
            Console.Error.WriteLine($"CX trigger admission failed before retirement: {error}");
            throw;
        }
    }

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
            if (e.Scene != scene || e.Payload != _id || e.Ptr == 0 || e.Highlighted || e.Half || e.Height != 0 ||
                !e.Outline.SequenceEqual(points) || e.Tris.Length != order.Length ||
                e.Min != new Vector3(48, 19, .05f) || e.Max != new Vector3(52, 21, .05f))
                throw new InvalidDataException("CX lost the exit identity or bounds.");
            for (int i = 0; i < order.Length; ++i)
                if (e.Tris[i] != points[order[i]]) throw new InvalidDataException("Wrong CX trigger face.");
            return e;
        }

        float height = polygon.GetProperty("height").GetSingle();
        float restoredHeight = polygon.GetProperty("restoredHeight").GetSingle();
        float signedControl = polygon.GetProperty("signedControl").GetSingle();
        uint foreign = data.RootElement.GetProperty(area == "dense_a" ? "dense_b" : "dense_a")
            .GetProperty("initial")[0].GetUInt32();
        if (height != 0 || restoredHeight != 0 || signedControl != -2 ||
            polygon.GetProperty("withdrawn")[0].GetDouble() != 0 || polygon.GetProperty("restored")[0].GetDouble() != 1 ||
            DbTriggers.SetStandaloneHighlight(scene, _id, 1, height, 1))
            throw new InvalidDataException("Invalid exit inputs or accepted highlight before admission.");

        _params = new TriggerParamsCheck(polygon, scene, _id);
        var first = Admit();
        Highlight(first, 1, height, 1, 0);
        _params.Initial(first, gui, foreign);
        if (DbTriggers.SetStandaloneHighlight(gui, _id, 0, 9, 0) ||
            DbTriggers.SetStandaloneHighlight(scene, foreign, 0, 9, 0) ||
            DbTriggers.SetStandaloneHighlight(scene, 0, 0, 9, 0) ||
            !first.Highlighted || !first.Half || first.Height != 0)
            throw new InvalidDataException("A foreign setter changed the live exit.");
        Highlight(first, 1, signedControl, 1, 2);
        Highlight(first, 0, -3.5f, 1, 3.5f);
        Highlight(first, 1, 1.25f, 0, 1.25f);
        if (DbTriggers.AddStandalone(scene, _id, points, order) || DbTriggers.RemoveStandalone(gui, _id) ||
            DbTriggers.Version != _version + 1 || DbTriggers.Count != 1 || DbTriggers.At(0) != first ||
            !DbTriggers.RemoveStandalone(scene, _id) || DbTriggers.RemoveStandalone(scene, _id))
            throw new InvalidDataException("Duplicate or foreign trigger ownership.");
        Retired(first, _version + 2);
        if (DbTriggers.SetStandaloneHighlight(scene, _id, 1, signedControl, 1))
            throw new InvalidDataException("CX accepted a withdrawn trigger highlight.");
        _entry = Admit();
        Highlight(_entry, 1, restoredHeight, 1, 0);
        _params.Restored(_entry);
        Array.Clear(points);
        Array.Clear(order);
    }

    private static void Highlight(DbTriggers.Entry entry, byte on, float height, byte half, float expected)
    {
        long before = DbTriggers.Version;
        if (!DbTriggers.SetStandaloneHighlight(entry.Scene, (uint)entry.Payload, on, height, half) ||
            entry.Highlighted != (on != 0) || entry.Height != expected || entry.Half != (half != 0) ||
            DbTriggers.Version != before || DbTriggers.Count != 1 || DbTriggers.At(0) != entry)
            throw new InvalidDataException("CX trigger highlight or admission identity changed unexpectedly.");
    }

    internal void BeforeFrame(int frame) => _params.BeforeFrame(_entry, frame);
    internal void Presented(int frame) => _params.Presented(frame);
    internal void Complete()
    {
        _params.Complete(_id);
        TriggerPickCheck.AfterPresentation(_entry);
    }

    internal void BeforeRevoke()
    {
        fixed (Vector3* address = _entry.Outline)
            if (DbTriggers.Count != 1 || DbTriggers.At(0) != _entry || DbTriggers.Version != _version + 3 ||
                !_entry.Highlighted || !_entry.Half || _entry.Height != 0 ||
                _entry.Ptr != (nint)address || _entry.Outline[0] == default || _entry.Tris[0] == default)
                throw new InvalidDataException("CX retained borrowed trigger inputs or lost the native key.");
    }

    private static void Retired(DbTriggers.Entry entry, long version)
    {
        if (DbTriggers.Count != 0 || DbTriggers.Version != version || RustHost.P17DbTriggerRemove(entry.Ptr))
            throw new InvalidDataException("A managed or Rust trigger survived removal.");
        TriggerParamsCheck.Retired(entry);
        GC.KeepAlive(entry);
    }

    internal void Released()
    {
        Retired(_entry, _version + 4);
        if (DbTriggers.SetStandaloneHighlight(_entry.Scene, _id, 0, 9, 0) ||
            !_entry.Highlighted || !_entry.Half || _entry.Height != 0)
            throw new InvalidDataException("CX accepted a revoked trigger highlight.");
        Console.WriteLine($"CX trigger highlight id={_id} authored=0 signed=-2/2 half=independent foreign=quiet restored=on retired=quiet");
        if (DbTriggers.RemoveStandalone(_entry.Scene, _id))
            throw new InvalidDataException("Removed a trigger from a revoked world.");
        Console.WriteLine($"CX trigger id={_id} outline=4 faces=2 rejected=7 duplicate=quiet readd=owned revoke=clean rust=clean");
    }
}
