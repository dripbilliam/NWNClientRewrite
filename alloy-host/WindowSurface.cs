using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal static unsafe partial class WindowInputs
{
    private static int[]? _rect;
    private static float _guiScale;

    [UnmanagedCallersOnly]
    private static float ReadGuiScale() => _guiScale;

    internal static void Attach()
    {
        if (_rect != null) throw new InvalidOperationException("Window inputs are already active.");
        int[] rect = GC.AllocateArray<int>(4, pinned: true);
        AttachClock();
#if !NWNANALOG_STANDALONE
        try
        {
            fixed (int* p = rect) SeamFrame.BindStandalone(p, p + 2, p + 3, &ReadGuiScale, PanelRect);
        }
        catch
        {
            DetachClock();
            throw;
        }
#endif
        _rect = rect;
        _guiScale = 1f;
    }

#if NWNANALOG_STANDALONE
    private static bool _frameBound, _guiBound;

    // GuiPassVk.ReplayNow submits the loading caption immediately. CX queues
    // any held commands first, so the hold can already be empty at present.
    internal static bool HasWorldCommands(CX.Graphics.Rhi.VkBackend vk, long submitsBefore) =>
        vk.HostFrameHeld || vk.Submits > submitsBefore;

    // Since v0.18.6 GuiPassVk.TakeNow allocates its own uniform arena on
    // the first notice, even when no menu or world frame has run.
    internal static void RequireAreaGui(CX.Graphics.Rhi.VkBackend vk)
    {
        if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
        if (!_guiBound || !GuiPass.HasWindowInput || !GuiPass.Armed ||
            !vk.OnOwnThread || vk.Faults != 0 || vk.HostFrameHeld)
            throw new InvalidOperationException("CX GUI startup failed before world admission.");
    }

    internal static void InstallMovies(CX.Framework.ExtenderLog log, CX.Framework.HookService hooks)
    {
        if (!_guiBound || _rect == null) throw new InvalidOperationException("Missing CX movie surface.");
        fixed (int* p = _rect) MovieService.BindWindow(p + 2, p + 3);
        new MovieService().Initialize(log, hooks);
        if (!MovieService.StandaloneArmed) throw new InvalidOperationException("CX movie service is not armed.");
    }

    internal static void BindGuiWindow(CX.Framework.ExtenderLog log, CX.Framework.HookService hooks)
    {
        if (!_frameBound || _rect == null) throw new InvalidOperationException("Missing CX window.");
        fixed (int* p = _rect) GuiPass.InstallForWindow(log, hooks, p);
        _guiBound = true;
    }

    // RenderPasses resolves the game's symbols first. No device or view request
    // has been published when the standalone session supplies its window.
    internal static void BindFrame()
    {
        int[] rect = _rect ?? throw new InvalidOperationException("Missing window inputs.");
        fixed (int* p = rect) SeamFrame.BindStandalone(p, &ReadGuiScale, PanelRect);
        _frameBound = true;
    }
#endif

    internal static void BindRecorder(CX.Framework.ExtenderLog log)
    {
        int[] rect = _rect ?? throw new InvalidOperationException("Missing recorder window inputs.");
        fixed (int* p = rect) NuiFlush.InstallStandalone(log, p + 2, p + 3);
    }

    internal static void PublishViewport(float guiScale, float delta)
    {
        int[] rect = _rect ?? throw new InvalidOperationException("Missing window inputs.");
        if (!float.IsFinite(guiScale) || guiScale <= 0)
            throw new ArgumentOutOfRangeException(nameof(guiScale));
        if (PresentTarget.Width <= 0 || PresentTarget.Height <= 0)
            throw new InvalidOperationException("Missing presentation target.");
        PublishSeconds(delta);
#if NWNANALOG_STANDALONE
        PublishQuickbarViewport(PresentTarget.Width, PresentTarget.Height);
#endif
        rect[2] = PresentTarget.Width;
        rect[3] = PresentTarget.Height;
        _guiScale = guiScale;
    }

    internal static void DetachWindow()
    {
        if (_rect == null) return;
        try
        {
#if NWNANALOG_STANDALONE
            if (_frameBound)
            {
                try { ReleaseSession(); }
                finally
                {
                    fixed (int* p = _rect)
                    {
                        try
                        {
                            if (_guiBound) GuiPass.ReleaseWindow(p);
                            _guiBound = false;
                        }
                        finally
                        {
                            try { ReleaseQuickbarViewport(); }
                            finally
                            {
                                SeamFrame.UnbindStandalone(p);
                                _frameBound = false;
                            }
                        }
                    }
                }
            }
#else
            SeamFrame.UnbindStandalone();
#endif
            _rect = null;
            _guiScale = 1f;
        }
        finally { DetachClock(); }
    }
}
