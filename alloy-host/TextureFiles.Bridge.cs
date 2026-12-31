using System.Runtime.InteropServices;
using System.Text;
using NWNAnalog.AlloyHost;
using static CX.Alloy.TexLoadRead;

namespace CX.Alloy.Db;

// Same fields as the extension. The path is copied into caller-owned UTF-8
// storage so a pending CX job never retains a Godot Variant or a callback.
[StructLayout(LayoutKind.Sequential)]
public struct TextureFile
{
    public int Kind;
    public uint Table;
    public long Offset;
    public int Stored, Plain, Compressed, Type;
    public int ManifestBytes, DirectoryBytes;
}

internal sealed unsafe partial class SessionCatalog
#if NWNANALOG_STANDALONE
    : TexRegistry.ITextureFiles
#endif
{
    private delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> _file;
    private byte[]? _path;
    internal int ShaderLocations { get; private set; }
    internal int RasterLocations { get; private set; }
    internal int PltLocations { get; private set; }

    internal TexLocation FileLocation(string name, ushort type)
    {
        Span<byte> key = stackalloc byte[256];
        Name(name, key);
        using var lookup = WorkTrace.Begin("resource.file.locate", resource: name, value: type);
        _path ??= new byte[32768 * 3 + 1];
        if (type == ShaderResource.ResTypeShd) ++ShaderLocations;
        TextureFile file = default;
        int length;
        fixed (byte* p = key, path = _path)
            length = _file(p, type, &file, path, _path.Length);
        if (length == 0)
        {
            WorkTrace.Event("resource.file.location", resource: name, value: type, result: "missing");
            return default;
        }
        if (length < 0 || length >= _path.Length || file.Type != type || file.Kind is < 1 or > 255)
        {
            WorkTrace.Event("resource.file.location", resource: name, value: type, result: "failed");
            throw new InvalidDataException($"Cannot locate {name}:{type} in the active catalog.");
        }
#if NWNANALOG_STANDALONE
        if (file.Kind == KindNwSync)
        {
            if (file.ManifestBytes != 40 || file.DirectoryBytes <= 0 ||
                _path.Length - length - file.ManifestBytes < file.DirectoryBytes)
                throw new InvalidDataException($"Invalid NWSync source for {name}:{type}.");
            OpenStore(Encoding.ASCII.GetString(_path, length, file.ManifestBytes),
                Encoding.UTF8.GetString(_path, length + file.ManifestBytes, file.DirectoryBytes));
        }
#endif
        var location = new TexLocation((byte)file.Kind, file.Table, Encoding.UTF8.GetString(_path, 0, length),
            file.Offset, file.Stored, file.Plain, file.Compressed != 0, type);
        // Successful location deliveries, including rechecks. CX owns the file reads.
        if (type is 3 or 2033) ++RasterLocations;
        if (type == 6) ++PltLocations;
        WorkTrace.Event("resource.file.location", resource: name, value: type, result: "found");
        return location;
    }

#if NWNANALOG_STANDALONE
    int TexRegistry.ITextureFiles.StorageKind(string name, ushort type)
    {
        if (!TexRegistry.CatalogAccessible) return 0;
        try
        {
            int kind = StorageKind(name, type);
            if (kind < 0) throw new InvalidDataException($"Cannot query {name}:{type} in the active catalog.");
            return kind;
        }
        catch (Exception error) { TexRegistry.CatalogFailed(error); return 0; }
    }

    TexLocation TexRegistry.ITextureFiles.LocateTexture(string name, ushort type)
    {
        if (!TexRegistry.CatalogAccessible) return default;
        try { return FileLocation(name, type); }
        catch (Exception error) { TexRegistry.CatalogFailed(error); return default; }
    }
#endif
}
