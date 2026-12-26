#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Ui;

namespace CX.Services.Spellbook;

public sealed partial class SpellbookService
{
    // Hold only the names requested by the four real CX windows. Texture
    // residency and the Vulkan name can change while the registry ID is held.
    private static readonly Dictionary<string, TexId> _spellImages = new(StringComparer.OrdinalIgnoreCase);
    private static TexRegistry.ITextureFiles? _spellFiles;

    private static void BindStandaloneArt()
    {
        var files = TexRegistry.TextureFiles ?? throw new InvalidOperationException("No spell artwork catalog.");
        if (_spellFiles != null || _spellImages.Count != 0)
            throw new InvalidOperationException("Previous spell artwork is still bound.");
        _spellFiles = files;
        _s.BookSkin.Raw.BindCatalog(files);
        _s.BookOverSkin.Raw.BindCatalog(files);
        _s.QcSkin.Raw.BindCatalog(files);
        _s.QcTipSkin.Raw.BindCatalog(files);
        _s.RadialSkin.Raw.BindCatalog(files);
        _s.CtxSkin.Raw.BindCatalog(files);
    }

    private static int StandaloneSpellTexture(string name)
    {
        if (_owner == null || _owner != StandaloneSpellCatalog.Owner || _spellFiles == null ||
            !ReferenceEquals(_spellFiles, TexRegistry.TextureFiles))
            throw new InvalidOperationException("Stale spell artwork request.");
        if (string.IsNullOrEmpty(name)) return 0;
        if (!_spellImages.TryGetValue(name, out var id))
        {
            id = TexRegistry.Acquire(name, TexKind.Plain);
            try
            {
                TexRegistry.CheckCatalogAccess();
                if (id.IsNull) return 0;
                _spellImages.Add(name, id);
            }
            catch { if (!id.IsNull) TexRegistry.Release(id); throw; }
        }
        // TextRig expects zero for an unresolved icon.
        return TexRegistry.Final(id) ? 0 : TextRig.ResolveSized(id, out _, out _);
    }

    private static void ReleaseStandaloneArt()
    {
        foreach (var id in _spellImages.Values) TexRegistry.Release(id);
        _spellImages.Clear();
        _spellFiles = null;
        _s.CtxSkin.Raw.ReleaseStandalone();
        _s.RadialSkin.Raw.ReleaseStandalone();
        _s.QcTipSkin.Raw.ReleaseStandalone();
        _s.QcSkin.Raw.ReleaseStandalone();
        _s.BookOverSkin.Raw.ReleaseStandalone();
        _s.BookSkin.Raw.ReleaseStandalone();
    }
}
#endif