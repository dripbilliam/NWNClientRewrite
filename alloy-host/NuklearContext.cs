using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Framework;
using CX.Rhi;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

// One window manager lifetime. The atlas and context must outlive the last
// queued label, and the device must outlive both. Only CX owns the texture.
internal sealed unsafe partial class NuklearContext : IDisposable
{
    private nint _owner;
    private uint _atlas;
    private bool _bound, _serverImages;
    private Inputs _inputs;
    internal Inputs Live => _owner != 0 ? _inputs : throw new ObjectDisposedException(nameof(NuklearContext));
    internal uint Atlas => _atlas;
    internal nuint Queued => nwn_nui_queued(_owner);

    internal static NuklearContext FromEmbeddedFont(ExtenderLog log) => new(log, EmbeddedFont(), 16);

    // Register before binding so the session sees the image source at login.
    // A failed bind unwinds only the registrations this context acquired.
    internal static NuklearContext FromServer(ExtenderLog log, Func<uint, bool> disclosed,
        Func<NuiItemIcons.ILookInput>? looks)
    {
        var owner = FromEmbeddedFont(log);
        try
        {
            NuiItemIcons.StartStandalone(owner.Live.Context, log, disclosed, looks);
            owner._serverImages = true;
            owner.Bind();
            return owner;
        }
        catch { owner.Dispose(); throw; }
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

    private static bool _dragInstalled;

    // The drag service subscribes for the process. Until its first login a
    // local NUI owner still needs the recorder's setting change notification.
    internal void InstallDrag(ExtenderLog log)
    {
        if (!_bound) throw new InvalidOperationException("Missing drag input owner.");
        if (_dragInstalled) return;
        CX.Services.NuiItems.ItemDragService.Init(log);
        _dragInstalled = true;
#if NWNANALOG_STANDALONE
        NuiKnobs.Enabled.Changed -= RefreshRecorder;
#endif
    }

#if NWNANALOG_STANDALONE
    private static void RefreshRecorder() => Capabilities.Refresh();
#endif

    internal void Bind()
    {
        var src = Live;
        if (_bound) throw new InvalidOperationException("NUI context is already bound.");
#if NWNANALOG_STANDALONE
        NuiFlush.BindStandalone(in src);
        if (!_dragInstalled) NuiKnobs.Enabled.Changed += RefreshRecorder;
#else
        NuiFlush.BindStandalone(src.Context, src.Commands, src.NullTexture, src.Convert, src.Clear,
            checked((uint)NativeLayout.Hidden), src.ContextSlot, src.WidgetSpace, nwn_nui_widget_layout(34));
#endif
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
#if NWNANALOG_STANDALONE
                if (_bound && !_dragInstalled) NuiKnobs.Enabled.Changed -= RefreshRecorder;
#endif
                _bound = false;
                try
                {
                    if (_serverImages) NuiItemIcons.StopStandalone(_inputs.Context);
                }
                finally
                {
                    _serverImages = false;
                    Release();
                }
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
