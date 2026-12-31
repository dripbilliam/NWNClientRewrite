using System.Runtime.InteropServices;
using CX.Alloy.Mdl;
using NWNAnalog.AlloyHost;

namespace CX.Alloy.Db;

// The session itself is CX's IModelSource. Only Locate and StillValid touch
// the catalog on its owner thread. The read runs on an independent catalog
// fork while cx-model waits for these original bytes and runs MdlParser.
internal sealed unsafe partial class SessionCatalog : IModelSource
{
    private delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> _locate;
    internal int ModelReads => Volatile.Read(ref _models);
    internal int WalkmeshReads => Volatile.Read(ref _walkmeshes);
    private int _modelParses;
    internal Action<ModelDef>? ObserveParsedModel { get; init; }

    internal void InstallModels()
    {
        if (!ReferenceEquals(TexRegistry.SessionSource, this) || ModelCache.Source != null || ModelCache.Resident != 0)
            throw new InvalidOperationException("A fresh area catalog must own Alloy's model source.");
        ModelCache.SetSource(this);
    }

    private readonly record struct Location(SessionCatalog Source, string Name, ushort Type, long Stamp,
                                           Task<(byte[]? Bytes, string? Error)> Read, long TraceParent);

    // The native worker owns this handle from successful submission until
    // completion, even when the corresponding CX job is cancelled on travel.
    private sealed class ReadJob(SessionCatalog source, ushort type, string? name = null)
    {
        // The callback and CX parse can run on different threads after Locate returns.
        // Retain the request ID, never a thread-bound scope or a native path.
        internal readonly long TraceParent = name == null ? 0 : WorkTrace.CurrentId;
        internal readonly TaskCompletionSource<(byte[]? Bytes, string? Error)> Receipt =
            new(TaskCreationOptions.RunContinuationsAsynchronously);

        internal void Receive(byte* data, int length, byte* error)
        {
            try
            {
                if (error != null || data == null || length <= 0 || length > TexLoadRead.MaxBytes)
                {
                    if (TraceParent != 0)
                        WorkTrace.Event("resource.model.delivery", resource: name, value: type,
                            result: "failed", parent: TraceParent);
                    Receipt.SetResult((null, Marshal.PtrToStringUTF8((nint)error) ?? $"Invalid resource size {length}."));
                    return;
                }
                var bytes = new ReadOnlySpan<byte>(data, length).ToArray();
                Interlocked.Add(ref source._bytes, length);
                if (type == 2016) Interlocked.Increment(ref source._walkmeshes);
                else Interlocked.Increment(ref source._models);
                if (TraceParent != 0)
                    WorkTrace.Event("resource.model.delivery", resource: name, value: type,
                        result: "read", bytes: length, parent: TraceParent);
                Receipt.SetResult((bytes, null));
            }
            catch (Exception ex) { Receipt.TrySetResult((null, ex.Message)); }
        }
    }

    [UnmanagedCallersOnly]
    private static void Complete(nint context, byte* data, int length, byte* error)
    {
        var handle = GCHandle.FromIntPtr(context);
        try { ((ReadJob)handle.Target!).Receive(data, length, error); }
        finally { handle.Free(); }
    }

    // A null job rechecks the binding without opening or scheduling a file.
    private long Locate(string name, ushort type, ReadJob? job = null)
    {
        Span<byte> key = stackalloc byte[256];
        Name(name, key);
        fixed (byte* p = key)
        {
            if (job == null)
            {
                long stamp = _locate(p, type, 0, null);
                if (WorkTrace.Active)
                    WorkTrace.Event("resource.catalog.probe", resource: name, value: type,
                        result: stamp > 0 ? "found" : stamp == 0 ? "missing" : "failed");
                return stamp;
            }
            var handle = GCHandle.Alloc(job);
            long result = _locate(p, type, GCHandle.ToIntPtr(handle), &Complete);
            if (result <= 0) handle.Free();
            return result;
        }
    }

    object? IModelSource.Locate(string resref, out string? why)
    {
        bool wok = resref.EndsWith(ModelFeed.WokSuffix, StringComparison.OrdinalIgnoreCase);
        string name = wok ? resref[..^ModelFeed.WokSuffix.Length] : resref;
        ushort type = wok ? (ushort)2016 : (ushort)2002;
        using var request = WorkTrace.Begin("resource.model.locate", resource: name, value: type);
        var job = new ReadJob(this, type, name);
        long stamp = Locate(name, type, job);
        if (job.TraceParent != 0)
            WorkTrace.Event("resource.model.dispatch", resource: name, value: type,
                result: stamp > 0 ? "queued" : stamp == 0 ? "missing" : "failed");
        why = stamp == 0 ? $"Missing {resref} in the session catalog." :
            stamp < 0 ? $"Could not request {resref} from the session catalog." : null;
        return stamp > 0 ? new Location(this, name, type, stamp, job.Receipt.Task, job.TraceParent) : null;
    }

    ModelDef? IModelSource.Parse(object token, out string? why)
    {
        var location = (Location)token;
        if (Environment.CurrentManagedThreadId == _thread || !ReferenceEquals(location.Source, this))
        {
            why = "CX model read outside its worker or catalog generation.";
            return null;
        }
        (byte[]? bytes, string? error) delivery;
        using (location.TraceParent == 0 ? default : WorkTrace.Begin("resource.model.wait",
            resource: location.Name, value: location.Type, parent: location.TraceParent))
            delivery = location.Read.GetAwaiter().GetResult();
        var (bytes, error) = delivery;
        if (bytes == null) { why = error; return null; }
        Interlocked.Increment(ref _modelParses);
        ModelDef? result;
        using (location.TraceParent == 0 ? default : WorkTrace.Begin("resource.model.decode",
            resource: location.Name, value: location.Type, parent: location.TraceParent))
        {
            result = MdlParser.Parse(bytes, location.Name, out why);
            if (location.TraceParent != 0)
                WorkTrace.Event("resource.model.decoded", resource: location.Name, value: location.Type,
                    result: result == null ? "failed" : result.Refusals > 0 ? "refused" : "ok");
        }
        if (result is { Refusals: 0 }) ObserveParsedModel?.Invoke(result);
        if (result is not { Refusals: > 0 }) return result;
        why = $"Incomplete {location.Name}. {result.RefusalNote}";
        return null;
    }

    bool IModelSource.StillValid(object token, out string? why)
    {
        var location = (Location)token;
        // Publish can drain a previous request during an unrelated object's admission.
        using var binding = location.TraceParent == 0 ? default : WorkTrace.Begin("resource.model.recheck",
            resource: location.Name, value: location.Type, parent: location.TraceParent);
        if (ReferenceEquals(location.Source, this) && ReferenceEquals(TexRegistry.SessionSource, this) &&
            location.Stamp == Locate(location.Name, location.Type))
        {
            why = null;
            return true;
        }
        if (location.TraceParent != 0)
            WorkTrace.Event("resource.model.binding", resource: location.Name, value: location.Type, result: "stale");
        why = $"Stale catalog binding for {location.Name}:{location.Type}.";
        return false;
    }

    // CX distinguishes an absent model from a catalog winner it could not parse.
    internal bool HasModel(string name)
    {
        long stamp = Locate(name, 2002);
        if (stamp < 0) throw new InvalidDataException($"Could not check the model for {name}.");
        return stamp > 0;
    }

    // Missing walkmeshes are optional. Reject a present but unreadable winner.
    internal bool HasWalkmesh(string name)
    {
        long stamp = Locate(name, 2016);
        if (stamp < 0) throw new InvalidDataException($"Could not check the walkmesh for {name}.");
        return stamp > 0;
    }
}
