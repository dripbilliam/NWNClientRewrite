using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Framework;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

// One window manager lifetime. The atlas and context must outlive the last
// queued label, and the device must outlive both. Only CX owns the texture.
internal sealed unsafe class NuklearContext : IDisposable
{
    internal const string Library = "nwnnui";
    [StructLayout(LayoutKind.Sequential)]
    internal struct Inputs
    {
        internal nint Context, Commands, NullTexture, Convert, Clear;
        internal nint ContextSlot, WidgetSpace, Hovered;
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Layout
    {
        internal int ContextSize, Delta, Count, Offset, Memory, Allocated, Begin, Seq;
        internal int WindowSize, Next, Hidden;
        internal int WinSeq, WinName, WinFlags, WinBounds, WinBufBegin, WinBufEnd, WinBufLast;
        internal int CmdType, CmdNext;
        internal int CmdScissorX, CmdScissorY, CmdScissorW, CmdScissorH;
        internal int CmdRectFilledX, CmdRectFilledY, CmdRectFilledW, CmdRectFilledH;
        internal int CmdLineColor, CmdCurveColor, CmdRectColor, CmdRectFilledColor, CmdRectMultiLeft;
        internal int CmdCircleColor, CmdCircleFilledColor, CmdArcColor, CmdArcFilledColor;
        internal int CmdTriangleColor, CmdTriangleFilledColor, CmdPolygonColor, CmdPolygonFilledColor;
        internal int CmdPolylineColor, CmdTextBackground, CmdImageHandle, CmdImageColor;
        internal int WindowCount;
    }

    [DllImport(Library)] private static extern nint nwn_nui_bake(byte* bytes, int len, float height,
        out nint rgba, out int width, out int rows);
    [DllImport(Library)] private static extern int nwn_nui_attach(nint owner, uint name, out Inputs inputs, nuint bytes);
    [DllImport(Library)] private static extern void nwn_nui_release(nint owner);
    [DllImport(Library)] private static extern nuint nwn_nui_queued(nint owner);
    [DllImport(Library)] private static extern Layout* nwn_nui_layout_checked(nuint bytes);
    [DllImport(Library)] private static extern nint nwn_nui_widget_layout(nuint count);

    private nint _owner;
    private uint _atlas;
    private bool _bound;
    private Inputs _inputs;
    internal static Layout NativeLayout
    {
        get
        {
            Layout* layout = nwn_nui_layout_checked((nuint)sizeof(Layout));
            if (layout == null) throw new InvalidDataException("Nuklear field layout does not match this host.");
            return *layout;
        }
    }
    internal Inputs Live => _owner != 0 ? _inputs : throw new ObjectDisposedException(nameof(NuklearContext));
    internal uint Atlas => _atlas;
    internal nuint Queued => nwn_nui_queued(_owner);

    internal static NuklearContext FromEmbeddedFont(ExtenderLog log) => new(log, EmbeddedFont(), 16);

    private static byte[] EmbeddedFont()
    {
        using var ttf = typeof(Program).Assembly.GetManifestResourceStream("DejaVuSans")
            ?? throw new InvalidDataException("The NUI font is missing.");
        byte[] font = new byte[checked((int)ttf.Length)];
        ttf.ReadExactly(font);
        return font;
    }

    // CPU input check only. Use real baked glyph metrics and inspect the
    // Nuklear command queue before clearing it. Never register a GPU source.
    internal static void CheckLocalInput(Action<nint, Action<bool>> run)
    {
        byte[] font = EmbeddedFont();
        nint owner;
        fixed (byte* data = font)
            owner = nwn_nui_bake(data, font.Length, 16, out _, out _, out _);
        if (owner == 0) throw new InvalidOperationException("Nuklear font bake failed.");
        try
        {
            if (nwn_nui_attach(owner, VkTextures.NewName(), out var input, (nuint)sizeof(Inputs)) == 0 ||
                input.Context == 0 || input.Clear == 0)
                throw new InvalidOperationException("Nuklear context creation failed.");
            run(input.Context, populated =>
            {
                if ((nwn_nui_queued(owner) != 0) != populated)
                    throw new InvalidOperationException("Unexpected local window command queue.");
                ((delegate* unmanaged[Cdecl]<nint, void>)input.Clear)(input.Context);
            });
        }
        finally { nwn_nui_release(owner); }
    }

    internal NuklearContext(ExtenderLog log, ReadOnlySpan<byte> font, float height)
    {
        if (font.IsEmpty || !float.IsFinite(height) || height <= 0) throw new ArgumentException("Missing NUI font.");
        var vk = VkTextures.Device(log) ?? throw new InvalidOperationException(VkTextures.Absent(log));
        nint rgba;
        int w, h;
        fixed (byte* data = font)
            _owner = nwn_nui_bake(data, font.Length, height, out rgba, out w, out h);
        if (_owner == 0) throw new InvalidOperationException("Nuklear rejected the NUI font.");
        try
        {
            if (w <= 0 || h <= 0 || rgba == 0) throw new InvalidDataException("Empty NUI atlas.");
            ReadOnlySpan<byte> pixels = new((void*)rgba, checked(w * h * 4));
            _atlas = VkTextures.NewName();
            var sampler = new SamplerDesc(Filter.Linear, Filter.Linear, MipMode.None, Wrap.Clamp);
            if (VkTextures.Create(vk, _atlas, Format.Rgba8, w, h, 1, false, sampler, "NUI font atlas").IsNull ||
                !VkTextures.Upload(vk, _atlas, 0, pixels) || !VkTextures.Resident(_atlas))
                throw new InvalidOperationException("CX refused the NUI font texture.");
            if (nwn_nui_attach(_owner, _atlas, out _inputs, (nuint)sizeof(Inputs)) == 0 || _inputs.Hovered == 0 || _inputs.Context == 0 || _inputs.Commands == 0 ||
                _inputs.Convert == 0 || _inputs.Clear == 0 || _inputs.NullTexture == 0 ||
                _inputs.ContextSlot == 0 || *(nint*)_inputs.ContextSlot != _inputs.Context || _inputs.WidgetSpace == 0 ||
                *(uint*)_inputs.NullTexture != _atlas)
                throw new InvalidOperationException("Incomplete Nuklear context or font binding.");
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    internal void Bind()
    {
        var src = Live;
        if (_bound) throw new InvalidOperationException("NUI context is already bound.");
        NuiFlush.BindStandalone(src.Context, src.Commands, src.NullTexture, src.Convert, src.Clear,
            checked((uint)NativeLayout.Hidden), src.ContextSlot, src.WidgetSpace, nwn_nui_widget_layout(34));
        _bound = true;
    }

    public void Dispose()
    {
        if (_owner == 0) return;
        try
        {
            if (_bound) NuiFlush.UnbindStandalone(_inputs.Context);
        }
        finally
        {
            // A rejected detach during a widget callback leaves CX using the
            // native context. A failed announcement after detach does not.
            if (!_bound || !NuiFlush.OwnsStandalone(_inputs.Context))
            {
                _bound = false;
                Release();
            }
        }
    }

    private void Release()
    {
        _inputs = default;
        nwn_nui_release(_owner);
        _owner = 0;
        if (_atlas != 0) VkTextures.Forget(_atlas);
        _atlas = 0;
    }
}
