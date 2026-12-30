namespace CX.Alloy.Db;

// CX takes the original resource bytes by game resref and resource type.
// Only the standalone command-line probe uses InstalledScene as its source.
internal interface IResourceSource
{
    byte[]? Read(string name, ushort type);
    int StorageKind(string name, ushort type);
}

internal static unsafe partial class TexRegistry
{
    private static IResourceSource? _sessionSource;
    internal static IResourceSource? SessionSource
    {
        get => _sessionSource;
        set
        {
#if NWNANALOG_STANDALONE
            BindCatalog(value == null ? null : ReadSessionBytes, value as ITextureFiles);
            if (!ReferenceEquals(value, _sessionSource) && _sessionSource is SessionCatalog previous)
                previous.CloseStore();
#else
            Catalog = value == null ? null : new StandaloneCatalog(ReadRasterResource, RasterWinner, value.StorageKind);
            ShaderResource.FreshLooseOverride = value == null ? null : value.Read;
#endif
            _catalogFailure = null;
            _sessionSource = value;
        }
    }

    // CX acquires the reference before calling the catalog. Let it return
    // that ID to its owner even on a broken read. Stop all further catalog
    // probes until detach and report the first error at the host boundary.
    private static Exception? _catalogFailure;

#if NWNANALOG_STANDALONE
    internal static bool CatalogAccessible => _catalogFailure == null;
    internal static void CatalogFailed(Exception error) => _catalogFailure ??= error;

    private static byte[]? ReadSessionBytes(string name, ushort type, out string? why)
    {
        why = null;
        if (_catalogFailure == null)
        {
            try { return SessionSource!.Read(name, type); }
            catch (Exception error) { _catalogFailure = error; }
        }
        why = _catalogFailure.Message;
        return null;
    }
#else
    private static byte[]? ReadRasterResource(string name, ushort type)
    {
        if (_catalogFailure != null) return null;
        try { return SessionSource!.Read(name, type); }
        catch (Exception error) { _catalogFailure = error; return null; }
    }

    private static ushort RasterWinner(string name)
    {
        if (_catalogFailure != null) return 0;
        try { return TexLoad.CatalogRaster(SessionSource!, name); }
        catch (Exception error) { _catalogFailure = error; return 0; }
    }
#endif

    internal static void CheckCatalogAccess()
    {
        if (_catalogFailure is { } error)
            throw new InvalidDataException($"Alloy catalog access failed. {error.Message}", error);
    }
}
