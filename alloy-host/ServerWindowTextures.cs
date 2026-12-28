using CX.Alloy;
using CX.Alloy.Db;
using CX.Services.Radial;
using CX.Ui;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// One hold per resref per window, including repeated rows and subimages.
// Only the registry reference survives a flush, never a Vulkan texture name.
internal sealed class ServerWindowTextures : IDisposable
{
    private readonly HashSet<string> _frame = new(StringComparer.OrdinalIgnoreCase);
#if NWNANALOG_STANDALONE
    private readonly Dictionary<string, TexId> _held = new(StringComparer.OrdinalIgnoreCase);
    private TexRegistry.ITextureFiles? _catalog;
    private nint _context;
    private static int _references;
    internal static bool HasWindowImages(nint context) => _references != 0 && NuiFlush.OwnsStandalone(context);
#else
    private readonly HashSet<string> _held = new(StringComparer.OrdinalIgnoreCase);
#endif
    internal int Count => _held.Count;

    internal int Use(nint context, string name, out int width, out int height, bool allowMissing = false)
    {
#if NWNANALOG_STANDALONE
        if (!NuiFlush.StandaloneLive || !NuiFlush.OwnsStandalone(context) || TexRegistry.TextureFiles == null ||
            (Count != 0 && (context != _context || !ReferenceEquals(_catalog, TexRegistry.TextureFiles))))
            throw new InvalidOperationException("Missing or stale CX window catalog.");
        if (string.IsNullOrEmpty(name) || name.Length > RadialIcons.ResRefLen ||
            name.Contains('\0') || !System.Text.Ascii.IsValid(name))
            throw new ArgumentException("Invalid window image resref.", nameof(name));
        if (!_held.ContainsKey(name))
        {
            // A held resref can name absent art. Let CX retain its failed
            // lookup until the hold ends, just as it retains a pending one.
            var id = allowMissing ? TexRegistry.Acquire(name, TexKind.Plain) : ItemArtwork.AcquireIcon(name, TexKind.Plain);
            if (id.IsNull) throw new InvalidOperationException("No CX texture slot for " + name);
            try
            {
                TexRegistry.CheckCatalogAccess();
                _held.Add(name, id);
            }
            catch { TexRegistry.Release(id); throw; }
            _catalog = TexRegistry.TextureFiles;
            _context = context;
            _references++;
        }
        if (allowMissing && TexRegistry.Final(_held[name]))
        {
            _frame.Add(name);
            width = height = 0;
            return 0;
        }
#else
        if (_held.Add(name))
        {
            try { TextRig.HoldStandaloneIcon(name); }
            catch { _held.Remove(name); throw; }
        }
#endif
        try
        {
            int texture = ResolveHeld(name, out width, out height);
            _frame.Add(name);
            return texture;
        }
        catch { Drop(name); throw; }
    }

    internal int ResolveHeld(string name, out int width, out int height)
    {
#if NWNANALOG_STANDALONE
        if (!_held.TryGetValue(name, out var id) || !NuiFlush.OwnsStandalone(_context) ||
            !ReferenceEquals(_catalog, TexRegistry.TextureFiles))
            throw new InvalidOperationException("No live window image for " + name);
        return TextRig.ResolveSized(id, out width, out height);
#else
        if (!_held.Contains(name)) throw new InvalidOperationException("No held window image for " + name);
        return TextRig.ResolveSized(name, out width, out height);
#endif
    }

    private void Drop(string name)
    {
#if NWNANALOG_STANDALONE
        if (!_held.Remove(name, out var id)) return;
        _references--;
        if (Count == 0) { _catalog = null; _context = 0; }
        TexRegistry.Release(id);
#else
        if (_held.Remove(name)) TextRig.DropStandaloneIcon(name);
#endif
    }

    internal void Sweep()
    {
#if NWNANALOG_STANDALONE
        foreach (string name in _held.Keys)
#else
        foreach (string name in _held)
#endif
            if (!_frame.Contains(name)) Drop(name);
        _frame.Clear();
    }

    public void Dispose()
    {
        _frame.Clear();
        Sweep();
    }

    internal static NativeImage Region(int tid, int width, int height, float x, float y, float w, float h)
    {
        if (w <= 0 || h <= 0) return nk_image_id(tid);

        // The server supplies pixel coordinates. Keep the native uint16 fields
        // in range before the C cast, leaving subimage UVs to Nuklear.
        static ushort Pixel(float value) => unchecked((ushort)(int)(value % 65536f));
        var rect = new Bounds
        {
            X = Pixel(x),
            Y = Pixel(y),
            W = Pixel(w), H = Pixel(h)
        };
        return nk_subimage_id(tid, checked((ushort)width), checked((ushort)height), rect);
    }
}