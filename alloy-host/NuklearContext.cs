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
    }

    [StructLayout(LayoutKind.Sequential)]
    internal struct Layout
    {
        internal int ContextSize, Delta, Count, Offset, Memory, Allocated, Begin, Seq;
        internal int WindowSize, Next, Hidden;
    }

    [DllImport(Library)] private static extern nint nwn_nui_bake(byte* bytes, int len, float height,
        out nint rgba, out int width, out int rows);
    [DllImport(Library)] private static extern int nwn_nui_attach(nint owner, uint name, out Inputs inputs);
    [DllImport(Library)] private static extern void nwn_nui_release(nint owner);
    [DllImport(Library)] private static extern nuint nwn_nui_queued(nint owner);
    [DllImport(Library)] private static extern Layout* nwn_nui_layout();

    private nint _owner;
    private uint _atlas;
    private Inputs _inputs;
    internal static Layout NativeLayout => *nwn_nui_layout();
    internal Inputs Live => _owner != 0 ? _inputs : throw new ObjectDisposedException(nameof(NuklearContext));
    internal uint Atlas => _atlas;
    internal nuint Queued => nwn_nui_queued(_owner);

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
            if (nwn_nui_attach(_owner, _atlas, out _inputs) == 0 || _inputs.Context == 0 || _inputs.Commands == 0 ||
                _inputs.Convert == 0 || _inputs.Clear == 0 || _inputs.NullTexture == 0 ||
                *(uint*)_inputs.NullTexture != _atlas)
                throw new InvalidOperationException("Incomplete Nuklear context or font binding.");
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    public void Dispose()
    {
        if (_owner == 0) return;
        _inputs = default;
        nwn_nui_release(_owner);
        _owner = 0;
        if (_atlas != 0) VkTextures.Forget(_atlas);
        _atlas = 0;
    }
}
