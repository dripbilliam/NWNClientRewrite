#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Rhi;
using CX.Services.Radial;

namespace CX.Services.Nui;

internal static unsafe partial class NuiItemIcons
{
    private static int _windowImages;
    internal static bool HasWindowImages(nint context) => context == _owner && _windowImages != 0;

    internal sealed class StandaloneImage : IDisposable
    {
        private readonly nint _context = _owner;
        private readonly TexRegistry.ITextureFiles? _catalog = TexRegistry.TextureFiles;
        private readonly string? _look;
        private readonly long _palette = PltPalettes.Loads;
        private readonly TexId _plain;
        private bool _released;
        internal readonly string Name;
        internal readonly IconSource? Source;
        internal readonly uint Texture;
        internal bool Known => Source != null;

        internal StandaloneImage(IconSource? source, ushort type, string? look = null)
        {
            _look = look;
            Source = source;
            Name = Marshal.PtrToStringAnsi((nint)_ref) ?? throw new InvalidOperationException("Missing CX item name.");
            if (type == ResAny)
            {
                _plain = ItemArtwork.AcquireIcon(Name, TexKind.Plain);
                try { TexRegistry.CheckCatalogAccess(); }
                catch { TexRegistry.Release(_plain); throw; }
            }
            else Texture = UploadResult(Name);
            _windowImages++;
        }

        private bool Current => !_released && _context == _owner && ReferenceEquals(_catalog, TexRegistry.TextureFiles);
        internal bool Matches(IconSource? source) => Current && _look == null &&
            ReferenceEquals(source, Source) && (source?.Rows.Length is not > 0 || _palette == PltPalettes.Loads);
        internal bool MatchesLook(string key) => Current && _look == key && _palette == PltPalettes.Loads;

        internal int Resolve(out int w, out int h)
        {
            if (!Current || !NuiFlush.OwnsStandalone(_context))
                throw new ObjectDisposedException(nameof(StandaloneImage));
            return _plain.IsNull
                ? CX.Ui.TextRig.ResolveSized(Texture, out w, out h)
                : CX.Ui.TextRig.ResolveSized(_plain, out w, out h);
        }

        public void Dispose()
        {
            if (_released) return;
            _released = true;
            try
            {
                if (!_plain.IsNull) TexRegistry.Release(_plain);
                else VkTextures.Forget(Texture);
            }
            finally { _windowImages--; }
        }
    }

    internal static uint ClientItemId(uint serverId) => serverId | ImageNames.ServerIdBit;

    internal static StandaloneImage? LoadStandalone(nint context, string key, StandaloneImage? held)
    {
        if (_owner == 0 || context != _owner || !NuiFlush.OwnsStandalone(context) || _ref != null)
            throw new InvalidOperationException("Stale or busy window item owner.");
        if (!ItemsBound() || !IconsEnabled) return null;
        if (!ImageNames.TryItem(key, out uint oid)) return LoadLook(key, held);
        uint client = ClientItemId(oid);
        // The disclosure callback can supply or retire a world item. Only
        // after it returns is the current area's artwork identity meaningful.
        var source = _disclosed!(client) ? ItemArtwork.FindStandaloneItem(client) : null;
        if (held != null && held.Matches(source)) return held;
        byte* name = stackalloc byte[RefLen + 1];
        _ref = name;
        try
        {
            if (!PrepareItem(oid, 0, 0, source, out ushort type))
                throw new InvalidOperationException("CX could not prepare a server item image.");
            TexRegistry.CheckCatalogAccess();
            return new StandaloneImage(source, type);
        }
        finally { _ref = null; _b64Len = 0; }
    }

    private static uint UploadResult(string name)
    {
        var vk = VkTextures.Device(_log) ?? throw new InvalidOperationException(VkTextures.Absent(_log));
        if (_b64Len == 0 || _tga == null) throw new InvalidOperationException("Missing CX item raster.");
        // Emit reuses its backing array. Give CX's decoder only this emission.
        if (RasterReader.ParseTga(_tga, out var t, out var why) != RasterReader.Verdict.Pixels || t.Px != 4)
            throw new InvalidOperationException(why ?? "Invalid CX item TGA.");
        byte[] pixels = new byte[t.Bytes];
        if (!RasterReader.DecodeTga(_tga.AsSpan(0, checked(TgaHeader + t.Bytes)), t, pixels))
            throw new InvalidOperationException("CX rejected the emitted item TGA.");
        uint tex = VkTextures.NewName();
        try
        {
            var sampler = new SamplerDesc(Filter.Linear, Filter.Linear, MipMode.None, Wrap.Clamp);
            VkTextures.Create(vk, tex, Format.Rgba8, t.W, t.H, 1, false, sampler, name);
            if (!VkTextures.Has(tex) || !VkTextures.Upload(vk, tex, 0, pixels))
                throw new InvalidOperationException("CX refused a composed item image.");
            return tex;
        }
        catch { VkTextures.Forget(tex); throw; }
    }
}
#endif