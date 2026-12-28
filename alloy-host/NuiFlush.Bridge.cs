#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Engine;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace CX.Alloy;

// NWNAnalog owns the context and its atlas. The same CX recorder that serves
// the executable consumes its queue once, between GuiPass and SeamDraw.
internal static unsafe partial class NuiFlush
{
    // FrameRegistry.Global retains callbacks for its lifetime, even if a
    // window is released and installed again before the registry seals.
    private static bool _registered, _standalone, _recording;
    private static nint _context;

    internal static bool StandaloneLive => _standalone && _armed && !_stoodDown && _context != 0;
    internal static bool OwnsStandalone(nint ctx) => _standalone && ctx != 0 && ctx == _context;
    internal static long StandaloneFrames => _frames;
    internal static long StandaloneCommands => _cmdsDrawn;
    internal static int StandaloneLayers { get; private set; }

    internal static void InstallStandalone(ExtenderLog log, int* width, int* height)
    {
        ArgumentNullException.ThrowIfNull(log);
        if (_standalone || _armed || _nkSlot != null || _layout != null || width == null || height == null ||
            !FrameDelta.Ready || !GuiPass.Capturing || FrameRegistry.Global.Sealed)
            throw new InvalidOperationException("Invalid window recorder installation.");
        _standalone = true;
        _screenW = width;
        _screenH = height;
        _log = log;
        try
        {
            PrepareBuffers();
            StartStyles();
            if (!_registered && !FrameRegistry.Global.Register(FramePhase.PrePresent, 8, StandaloneFrame, "NuiFlush.record", log))
                throw new InvalidOperationException("CX rejected the window recorder.");
            if (!_registered) RegisterCapability();
            _registered = true;
            Renderer.Gui.Changed += Capabilities.Refresh;
        }
        catch { ReleaseStandalone(); throw; }
    }

    internal static void BindStandalone(in NuklearContext.Inputs input)
    {
        if (!_standalone || _armed || _context != 0 || _stoodDown || input.Context == 0 ||
            input.ContextSlot == 0 || *(nint*)input.ContextSlot != input.Context ||
            input.Commands == 0 || input.Convert == 0 || input.Clear == 0 || input.NullTexture == 0 ||
            !VkTextures.Resident(*(uint*)input.NullTexture))
            throw new InvalidOperationException("Invalid native window owner.");
        NuiWindowLayout.Attach(input.Context);
        _ctxSlot = (nint*)input.ContextSlot;
        _context = input.Context;
        _texNull = input.NullTexture;
        _cmds = input.Commands;
        _convert = (NkConvertFn)input.Convert;
        _clear = (NkClearFn)input.Clear;
        _armed = true;
        try
        {
            NuiWidgetInput.Start(in input, _log ?? throw new InvalidOperationException("Missing recorder log."));
            try { CX.Services.Nui.CxWindows.StartStandalone(_context); }
            catch { NuiWidgetInput.Stop(_context); throw; }
        }
        catch
        {
            ClearOwner(_context);
            throw;
        }
        try
        {
            CX.Services.Nui.NuiHapticsService.StartStandalone(_context);
            Capabilities.Refresh();
        }
        catch
        {
            CX.Services.Nui.CxWindows.StopStandalone(_context);
            NuiWidgetInput.Stop(_context);
            ClearOwner(_context);
            throw;
        }
    }

    private static void StandaloneFrame()
    {
        if (!_standalone || _context == 0) return;
        if (_recording || !StandaloneLive || *_ctxSlot != _context || !GuiPass.Capturing ||
            *_screenW <= 0 || *_screenH <= 0)
            throw new InvalidOperationException("CX window recorder lost its source.");
        int layers = GuiCapture.LayerN, draws = GuiCapture.DrawN;
        long commands = _cmdsDrawn;
        _recording = true;
        try
        {
            // A busy widget still owns its queue. Only finish a published frame.
            NuiWidgetInput.Flush(_context);
            CX.Services.Nui.NuiHapticsService.CaptureStandalone(_ctxSlot);
            new NkContext(_context).DeltaTime = FrameDelta.Delta(0);
            try { RecordQueue(_context); }
            finally { FinishQueue(_context); }
            if (_cmdsDrawn - commands != GuiCapture.DrawN - draws)
                throw new InvalidOperationException("CX rejected a window draw.");
            StandaloneLayers = GuiCapture.LayerN - layers;
            _frames++;
        }
        finally { _recording = false; }
    }

    internal static void UnbindStandalone(nint ctx)
    {
        if (!OwnsStandalone(ctx) || _recording)
            throw new InvalidOperationException("Stale or busy native window owner.");
        if (CX.Services.Nui.NuiModelView.HasWindowImages(ctx) || CX.Services.Nui.NuiItemIcons.HasWindowImages(ctx) ||
            ServerWindowTextures.HasWindowImages(ctx) || CX.Services.Nui.HeldImageService.OwnsStandalone(ctx))
            throw new InvalidOperationException("A live window image still owns this context.");
        if (CX.Services.NuiItems.ItemMenuService.OwnsStandalone(ctx))
            throw new InvalidOperationException("A live item menu still owns this context.");
        if (CX.Services.Cards.CardService.Context == ctx)
            throw new InvalidOperationException("A live hover card service still owns this context.");
        NuiWidgetInput.RequireRelease(ctx);
        CX.Services.Nui.CxWindows.StopStandalone(ctx);
        NuiWidgetInput.Stop(ctx);
        ClearOwner(ctx);
        Capabilities.Refresh();
    }

    private static void ClearOwner(nint ctx)
    {
        if (CX.Services.Nui.NuiHapticsService.FeedbackOwner == ctx)
            CX.Services.Nui.NuiHapticsService.StopStandalone(ctx);
        NuiWindowLayout.Detach(ctx);
        _armed = _live = false;
        _ctxSlot = null;
        _context = _cmds = _texNull = 0;
        _convert = null;
        _clear = null;
        _frames = _cmdsDrawn = _empty = _grew = StandaloneLayers = 0;
    }

    internal static void ReleaseStandalone()
    {
        if (!_standalone) return;
        if (_context != 0) throw new InvalidOperationException("The window outlived its recorder.");
        Renderer.Gui.Changed -= Capabilities.Refresh;
        CX.Services.Nui.NuiKnobs.PolicyProbe.Changed -= SyncProbe;
        NativeMemory.Free(_layout);
        _layout = null;
        _vtx = [];
        _idx = [];
        _screenW = _screenH = null;
        _log = null;
        _stoodDown = _standalone = false;
    }
}
#endif
