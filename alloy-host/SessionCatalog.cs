using System.Text;
using NWNAnalog.AlloyHost;

namespace CX.Alloy.Db;

internal sealed unsafe partial class SessionCatalog : IResourceSource, IDisposable
{
    private readonly int _thread = Environment.CurrentManagedThreadId;
    private delegate* unmanaged<byte*, int, byte**, int> _read;
    private delegate* unmanaged<byte*, int, int> _kind;
    private int _models, _walkmeshes, _rasters, _plts, _materials, _txis;
    private long _bytes;
    internal string? TraceName { get; } = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_TRACE_TEXTURE");
    internal string? TraceDigest { get; private set; }
    internal int TraceReads { get; private set; }
    internal int RasterReads => _rasters;
    internal int PltReads => _plts;
    internal int MaterialRequests { get; private set; }
    internal int ShaderRequests { get; private set; }

    internal SessionCatalog(delegate* unmanaged<byte*, int, byte**, int> read, delegate* unmanaged<byte*, int, int> kind,
                            delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
                            delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file,
                            delegate* unmanaged<int, nint, delegate* unmanaged<nint, byte*, int, int>, int> names)
    {
        if (read == null) throw new ArgumentNullException(nameof(read));
        if (kind == null) throw new ArgumentNullException(nameof(kind));
        if (locate == null) throw new ArgumentNullException(nameof(locate));
        if (file == null) throw new ArgumentNullException(nameof(file));
        if (names == null) throw new ArgumentNullException(nameof(names));
        _names = names;
        _file = file;
        _read = read;
        _kind = kind;
        _locate = locate;
    }

    private void Name(string name, Span<byte> destination)
    {
        if (Environment.CurrentManagedThreadId != _thread)
            throw new InvalidOperationException("Resource access outside the active session thread.");
        ObjectDisposedException.ThrowIf(_read == null, this);
        if (string.IsNullOrWhiteSpace(name) || name.Contains('\0'))
            throw new InvalidDataException("Invalid resource name.");
        int length = Encoding.UTF8.GetBytes(name, destination[..^1]);
        destination[length] = 0;
    }

    partial void ObserveRaster(string name);

    public byte[]? Read(string name, ushort type)
    {
        Span<byte> key = stackalloc byte[256];
        Name(name, key);
        if (type is 2002 or 2016)
            throw new InvalidOperationException("Model and walkmesh reads require CX ModelCache.");
        if (type == MtrFeed.MtrResType) ++MaterialRequests;
        if (type == ShaderResource.ResTypeShd) ++ShaderRequests;
        using var request = WorkTrace.Begin("resource.catalog.read", resource: name, value: type);
        byte* data = null;
        int length;
        fixed (byte* p = key) length = _read(p, type, &data);
        // A catalog delivery can come from a cache. It is not proof of disk I/O.
        if (WorkTrace.Active)
            WorkTrace.Event("resource.catalog.delivery", resource: name, value: type,
                result: length == 0 ? "missing" : length < 0 || data == null ? "failed" : "read",
                bytes: length > 0 && data != null ? length : 0);
        if (length == 0) return null;
        if (length < 0 || data == null)
            throw new InvalidDataException($"Cannot read {name}:{type} from the active catalog.");
        // The native PackedByteArray is borrowed until the next catalog call.
        // CX parsers and texture jobs own the bytes they take from this call.
        byte[] bytes = new ReadOnlySpan<byte>(data, length).ToArray();
        if (TraceName != null && name == TraceName && type is 3 or 2033)
        {
            TraceDigest = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(bytes));
            ++TraceReads;
        }
        Interlocked.Add(ref _bytes, length);
        switch (type)
        {
            case 3 or 2033: ++_rasters; ObserveRaster(name); break;
            case 6: ++_plts; break;
            case MtrFeed.MtrResType: ++_materials; break;
            case 2022: ++_txis; break;
        }
        return bytes;
    }

    public int StorageKind(string name, ushort type)
    {
        Span<byte> key = stackalloc byte[256];
        Name(name, key);
        int kind;
        fixed (byte* p = key) kind = _kind(p, type);
        if (WorkTrace.Active)
            WorkTrace.Event("resource.catalog.kind", resource: name, value: type,
                result: kind < 0 ? "failed" : kind == 0 ? "missing" : "found");
        return kind;
    }

    internal object Stats => new
    {
        bytes = Interlocked.Read(ref _bytes), models = ModelReads, walkmeshes = WalkmeshReads,
        workerParses = Volatile.Read(ref _modelParses), residentModels = Mdl.ModelCache.Resident,
        rasters = _rasters, plts = _plts, materials = _materials, txis = _txis,
        rasterLocations = RasterLocations, pltLocations = PltLocations,
        materialRequests = MaterialRequests, shaderRequests = ShaderRequests
    };

    public void Dispose()
    {
        _read = null;
        _kind = null;
        _locate = null;
        _file = null;
        _names = null;
        _path = null;
    }
}
