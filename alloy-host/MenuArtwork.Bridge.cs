#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Ui;

namespace CX.Services.Radial;

public sealed unsafe partial class RadialService
{
    // Pins and child levels can request names absent from the initial slots.
    // Hold one registry reference per requested name until the whole menu closes.
    private sealed class MenuArtwork : IDisposable
    {
        private readonly TexRegistry.ITextureFiles _files = TexRegistry.TextureFiles ??
            throw new InvalidOperationException("No menu catalog.");
        private readonly Dictionary<string, TexId> _names = new(StringComparer.OrdinalIgnoreCase);

        internal TexId Held(string name) => _names.GetValueOrDefault(name);

        internal int Resolve(string name)
        {
            if (!ReferenceEquals(_files, TexRegistry.TextureFiles))
                throw new InvalidOperationException("Stale menu catalog.");
            if (string.IsNullOrEmpty(name)) return 0;
            if (!_names.TryGetValue(name, out var id))
            {
                id = TexRegistry.Acquire(name, TexKind.Plain);
                try
                {
                    TexRegistry.CheckCatalogAccess();
                    if (id.IsNull) return 0;
                    _names.Add(name, id);
                }
                catch { if (!id.IsNull) TexRegistry.Release(id); throw; }
            }
            return TexRegistry.Final(id) ? 0 : TextRig.ResolveSized(id, out _, out _);
        }

        public void Dispose()
        {
            foreach (var id in _names.Values) TexRegistry.Release(id);
            _names.Clear();
        }
    }

    private static int StandaloneMenuTexture(string name) => _root?.Art.Resolve(name) ??
        throw new InvalidOperationException("Menu artwork without a root.");

    // A lifetime check must never acquire a texture that the painter missed.
    internal static int StandaloneTid(string name)
    {
        var id = _root?.Art.Held(name) ?? default;
        if (id.IsNull) throw new InvalidOperationException($"Icon {name} not held.");
        return TextRig.ResolveSized(id, out _, out _);
    }
}
#endif