#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Text;
using CX.Framework;
using Microsoft.Win32.SafeHandles;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern nint cxrs_window_bands_open();

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern void cxrs_window_bands_close(nint handle);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_window_bands_table(SafeHandle handle, byte** fields, int count, int width);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_window_bands_language(SafeHandle handle, byte custom, byte* bytes, int length);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_window_bands_refs(SafeHandle handle, int* refs, int capacity);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_window_bands_text(SafeHandle handle, uint strref, out byte* bytes);
    }
}

namespace CX.Services.Nameplate
{
    // One area lends the active 2DA, language images and server overrides.
    // BandWords remains the only cache of resolved captions.
    internal sealed unsafe class BandSources : SafeHandleZeroOrMinusOneIsInvalid
    {
        private readonly Dictionary<uint, string> _overrides = new();
        private long? _revision;

        internal BandSources() : base(true)
        {
            SetHandle(RustHost.cxrs_window_bands_open());
            if (IsInvalid) throw new InvalidOperationException("CX damage table input unavailable.");
        }

        protected override bool ReleaseHandle()
        {
            RustHost.cxrs_window_bands_close(handle);
            return true;
        }

        internal void Begin(long revision)
        {
            ObjectDisposedException.ThrowIf(IsClosed, this);
            if (_revision == revision) return;
            _revision = revision;
            _overrides.Clear();
            BandWords.Stale();
        }

        internal void Table(byte** fields, int count, int width)
        {
            bool ok = RustHost.cxrs_window_bands_table(this, fields, count, width) != 0;
            if (!ok || width == 0) BandWords.WithdrawCaptions();
            BandWords.Stale();
            if (!ok) throw new InvalidDataException("Invalid physical damagelevels table.");
        }

        internal void Language(bool custom, ReadOnlySpan<byte> bytes)
        {
            bool ok;
            fixed (byte* data = bytes)
                ok = RustHost.cxrs_window_bands_language(this, custom ? (byte)1 : (byte)0, data, bytes.Length) != 0;
            if (!ok || bytes.IsEmpty) BandWords.WithdrawCaptions();
            BandWords.Stale();
            if (!ok) throw new InvalidDataException("Invalid active damage caption TLK.");
        }

        internal void SetOverride(uint strref, ReadOnlySpan<byte> bytes)
        {
            ObjectDisposedException.ThrowIf(IsClosed, this);
            if (bytes.IsEmpty) _overrides.Remove(strref);
            else _overrides[strref] = Encoding.Latin1.GetString(bytes);
            BandWords.Stale();
        }

        internal int ReadRows(Span<int> refs)
        {
            fixed (int* dst = refs)
                return RustHost.cxrs_window_bands_refs(this, dst, refs.Length);
        }

        internal string ReadText(uint strref)
        {
            ObjectDisposedException.ThrowIf(IsClosed, this);
            if (!_overrides.TryGetValue(strref, out var text))
            {
                int size = RustHost.cxrs_window_bands_text(this, strref, out byte* data);
                if (size < 0) throw new InvalidDataException("Invalid damage caption TLK span.");
                text = RustHost.DecodeLatin1Bytes(data, (nuint)size);
                GC.KeepAlive(this);
            }
            return Native.EngineText(text);
        }
    }

    internal static partial class BandWords
    {
        private static int ReadActiveRows(Span<int> refs) =>
            NameplateService.StandaloneInput?.Bands?.ReadRows(refs) ?? -1;

        private static string ReadActiveText(uint strref) =>
            NameplateService.StandaloneInput?.Bands?.ReadText(strref)
            ?? throw new InvalidOperationException("Damage caption source retired during lookup.");

        internal static void WithdrawCaptions()
        {
            _state.Captions = [];
            _state.Words = [];
        }

        internal static void ReleaseSource(PlateInput input)
        {
            input.Bands?.Dispose();
            input.Bands = null;
            WithdrawCaptions();
            Stale();
        }
    }
}
#endif
