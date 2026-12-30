#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Alloy.Db;

internal sealed unsafe partial class SessionCatalog
{
    internal ExtenderLog? StoreLog { private get; set; }
    private string? _manifest, _storeDirectory;

    // The catalog has already selected the winning physical resref. Publish
    // the real installed store on the session thread before the first offer.
    private void OpenStore(string manifest, string directory)
    {
        if (_manifest != null)
        {
            if (_manifest != manifest || !string.Equals(_storeDirectory, directory, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("CX requires a single active installed NWSync source.");
            if (!NwSyncReader.Armed) throw new InvalidOperationException("CX lost its NWSync reader.");
            return;
        }
        if (!ReferenceEquals(TexRegistry.SessionSource, this) || StoreLog == null ||
            !RustHost.P17AaNwSyncIsValidSha1Hex(manifest) || !Path.IsPathFullyQualified(directory))
            throw new InvalidDataException("Invalid active NWSync catalog.");
        NwSyncReader.Attach(StoreLog);
        NwSyncReader.Open(manifest, directory);
        _manifest = manifest;
        _storeDirectory = directory;
    }

    // EndCatalog settles outstanding texture work before detaching the owner.
    internal void CloseStore()
    {
        if (_manifest == null) return;
        NwSyncReader.Close(_manifest);
        NwSyncReader.CloseThread();
        _manifest = _storeDirectory = null;
    }
}
#endif
