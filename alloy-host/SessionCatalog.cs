using System.Text;

namespace CX.Alloy.Db;

// CX takes the original resource bytes by game resref and resource type.
// Only the standalone command-line probe uses InstalledScene as its source.
internal interface IResourceSource
{
    byte[]? Read(string name, ushort type);
    ushort RasterType(string name);
}

internal sealed unsafe class SessionCatalog : IResourceSource, IDisposable
{
    private readonly int _thread = Environment.CurrentManagedThreadId;
    private delegate* unmanaged<byte*, int, byte**, int> _read;
    private delegate* unmanaged<byte*, int> _raster;
    private int _models, _walkmeshes, _rasters, _plts, _materials, _txis;
    private long _bytes;
    internal int RasterReads => _rasters;
    internal int MaterialRequests { get; private set; }
    internal int ShaderRequests { get; private set; }

    internal SessionCatalog(delegate* unmanaged<byte*, int, byte**, int> read, delegate* unmanaged<byte*, int> raster)
    {
        if (read == null || raster == null) throw new ArgumentNullException(nameof(read));
        _read = read;
        _raster = raster;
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

    public byte[]? Read(string name, ushort type)
    {
        Span<byte> key = stackalloc byte[256];
        Name(name, key);
        if (type == MtrFeed.MtrResType) ++MaterialRequests;
        if (type == ShaderResource.ResTypeShd) ++ShaderRequests;
        byte* data = null;
        int length;
        fixed (byte* p = key) length = _read(p, type, &data);
        if (length == 0) return null;
        if (length < 0 || data == null)
            throw new InvalidDataException($"Cannot read {name}:{type} from the active catalog.");
        // The native PackedByteArray is borrowed until the next catalog call.
        // CX parsers and texture jobs own the bytes they take from this call.
        byte[] bytes = new ReadOnlySpan<byte>(data, length).ToArray();
        _bytes += length;
        switch (type)
        {
            case 2002: ++_models; break;
            case 2016: ++_walkmeshes; break;
            case 3 or 2033: ++_rasters; break;
            case 6: ++_plts; break;
            case MtrFeed.MtrResType: ++_materials; break;
            case 2022: ++_txis; break;
        }
        return bytes;
    }

    public ushort RasterType(string name)
    {
        Span<byte> key = stackalloc byte[256];
        Name(name, key);
        fixed (byte* p = key) return checked((ushort)_raster(p));
    }

    internal object Stats => new
    {
        bytes = _bytes, models = _models, walkmeshes = _walkmeshes,
        rasters = _rasters, plts = _plts, materials = _materials, txis = _txis,
        materialRequests = MaterialRequests, shaderRequests = ShaderRequests
    };

    public void Dispose()
    {
        _read = null;
        _raster = null;
    }
}
