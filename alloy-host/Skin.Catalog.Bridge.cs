#if NWNANALOG_STANDALONE
using CX.Alloy.Db;

namespace CX.Ui;

// A window opts in with its own catalog. CX still probes the policy-selected
// names in Arm and resolves the live Vulkan image and dimensions every Begin.
public sealed partial class Skin
{
    private TexRegistry.ITextureFiles? _catalog;
    private TexId[]? _partsHeld;

    internal void BindCatalog(TexRegistry.ITextureFiles catalog)
    {
        if (ReferenceEquals(catalog, _catalog)) return;
        if (_catalog != null || !ReferenceEquals(catalog, TexRegistry.TextureFiles))
            throw new InvalidOperationException("Stale skin catalog.");
        _catalog = catalog;
        Rearm();
    }

    private bool CatalogHas(string resref)
    {
        // Arm has already latched the current epoch at this point.
        _catalog ??= NWNAnalog.AlloyHost.LiveClient.ReadoutCatalog(this)
            ?? CX.Services.Chat.ChatService.ChatCatalog(this);
        if (_catalog == null) return false;
        if (!ReferenceEquals(_catalog, TexRegistry.TextureFiles))
            throw new InvalidOperationException("Skin lost its catalog.");
        string name = resref.ToLowerInvariant();
        foreach (ushort type in TexTypes)
        {
            int kind = _catalog.StorageKind(name, type);
            TexRegistry.CheckCatalogAccess();
            if (kind != 0) return true;
        }
        return false;
    }

    private TexId CatalogPart(int index)
    {
        if (!Armed || _catalog == null || !ReferenceEquals(_catalog, TexRegistry.TextureFiles))
            throw new InvalidOperationException("Unbound skin part.");
        _partsHeld ??= new TexId[_parts.Length];
        ref TexId id = ref _partsHeld[index];
        if (!id.IsNull) return id;
        try
        {
            id = TexRegistry.Acquire(_res[index], TexKind.Plain);
            TexRegistry.CheckCatalogAccess();
            bool ready = TexRegistry.EnsureResidentSync(id);
            TexRegistry.CheckCatalogAccess();
            if (!ready) throw new InvalidDataException($"CX cannot load skin texture {_res[index]}.");
            return id;
        }
        catch
        {
            ReleaseCatalogParts();
            Rearm();
            throw;
        }
    }

    private void ReleaseCatalogParts()
    {
        if (_partsHeld == null) return;
        foreach (TexId id in _partsHeld)
            if (!id.IsNull) TexRegistry.Release(id);
        Array.Clear(_partsHeld);
        Array.Clear(_tid);
        Array.Clear(_w);
        Array.Clear(_h);
        ClearBatches();
    }

    internal void ReleaseStandalone()
    {
        ReleaseCatalogParts();
        _catalog = null;
        Armed = false;
        Missing = _armedFor = "";
        Rearm();
    }
}

public sealed partial class KnobPanel
{
    internal void BindStandaloneArt()
    {
        var catalog = TexRegistry.TextureFiles ?? throw new InvalidOperationException("Missing settings catalog.");
        _chrome.Raw.BindCatalog(catalog);
        _rowArt.Raw.BindCatalog(catalog);
    }

    internal void ReleaseSkippedRowArt()
    {
        // When CX refuses the frame it skips the row skin entirely. Its old
        // references now belong to a policy the window is no longer using.
        if (!_chrome.Raw.Armed && _rowArt.Raw.Armed) _rowArt.Raw.ReleaseStandalone();
    }

    internal void ReleaseStandaloneArt()
    {
        _chrome.Raw.ReleaseStandalone();
        _rowArt.Raw.ReleaseStandalone();
    }
}
#endif