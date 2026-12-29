#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;

namespace NWNAnalog.AlloyHost;

// One hook manager for the lifetime of CX's native services. There is no nwmain hook commit here.
internal sealed class RendererSession : IDisposable
{
    private static bool _policyRegistered;
    private readonly ExtenderLog _log;
    private HookService? _hooks;
    private ModelCompilerBinding? _compiler;
    internal HookService Hooks => _hooks ?? throw new ObjectDisposedException(nameof(RendererSession));

    internal RendererSession(ExtenderLog log)
    {
        RustHost.RequireStandaloneRecords();
        _log = log;
        _hooks = new HookService(log);
    }

    internal void Initialize()
    {
        if (FrameRegistry.Global.Sealed || AlloyRenderer.ArmedForFrame)
            throw new InvalidOperationException("CX renderer startup is already committed.");
        new FramePump().Initialize(_log, Hooks);
        new AlloyRenderer().Initialize(_log, Hooks);
        if (!AlloyRenderer.ArmedForFrame || SeamDraw.Pass == null || DbFeed.Draw == null || !FrameDelta.Ready)
            throw new InvalidOperationException("CX declined the standalone renderer inputs.");
        if (!AlloyRenderer.Skinning)
            throw new InvalidOperationException("Alloy requires ownskin for the standalone world.");
        _compiler = new ModelCompilerBinding();
        new SceneInputs().Initialize(_log, Hooks);
        if (!RustHost.StartWindowTriggers(Hooks))
            throw new InvalidOperationException("CX refused the native trigger registry.");
        WindowInputs.BindFrame();
        if (!Shadows.Enabled.Boot || Shadows.Stage.Boot < 4 || !Shadows.Gather.V ||
            !CasterPass.InitializeArena(_log, Hooks))
            throw new InvalidOperationException("CX refused the standalone shadow pass.");
        if (RustHost.CasterSnapshot().Armed != 1)
            throw new InvalidOperationException("CX's native shadow service did not start.");
        WindowInputs.BindGuiWindow(_log, Hooks);
        // CxWindows registers its live capability for the whole process.
        // Only the bound server context can arm it in this application.
        if (!_policyRegistered)
        {
            KnobSurface.Register();
            NuiStatus.Register();
            CX.Services.Nui.CxWindows.Init(_log, Hooks);
            CX.Services.Nui.NuiWindowPlace.Init(_log, Hooks);
            new CX.Services.CombatText.CombatTextService().Initialize(_log, Hooks);
            new CX.Services.Nameplate.NameplateService().Initialize(_log, Hooks);
            _policyRegistered = true;
        }
        if (RustHost.NuiCxArmed) throw new InvalidOperationException("Unexpected original NUI window hooks.");
        // The accepted character can receive policy before the first area.
        // ServerPolicy binds only groups already declared by CX.
        _ = CX.Services.Interact.InteractKnobs.G;
        CameraWindow.Register(_log, Hooks);
        new CX.Services.Camera.PhotoModeService().Initialize(_log, Hooks);
        CX.Services.Camera.MouseLookService.RegisterWindowAim();
        CX.Services.Camera.TabTargetService.RegisterWindow(_log, Hooks);
        if (RustHost.cxrs_mouse_hud_register(FrameRegistry.Global.RustHandle) != 1)
            throw new InvalidOperationException("CX refused native HUD cursor registration.");
    }

    internal static void RequireShadowFrame()
    {
        var frames = FrameRegistry.Global;
        if (!frames.Sealed || frames.Names(FramePhase.PrePresent).Count(name => name == "SceneInputs.frameEdge") != 1)
            throw new InvalidOperationException("CX requires exactly one native shadow frame callback.");
        if (frames.Names(FramePhase.PrePresent).Count(name => name == "GuiPass.flush") != 1)
            throw new InvalidOperationException("CX requires exactly one GUI frame callback.");
        if (frames.Names(FramePhase.PostPresent).Count(name => name == "CameraService") != 1)
            throw new InvalidOperationException("CX requires exactly one camera callback.");
        if (frames.Names(FramePhase.PostPresent).Count(name => name == "PhotoMode") != 1 ||
            frames.Names(FramePhase.Start).Count(name => name == "PhotoPanel.tick") != 1)
            throw new InvalidOperationException("CX requires the Photo Mode camera and panel callbacks.");
        if (frames.Names(FramePhase.PostPresent).Count(name => name == "AimAssist") != 1)
            throw new InvalidOperationException("CX requires exactly one native aim callback.");
        if (frames.Names(FramePhase.PostPresent).Count(name => name == "TabTarget") != 1)
            throw new InvalidOperationException("CX requires exactly one native target callback.");
        if (frames.Names(FramePhase.PostPresent).Count(name => name == "MouseLook.hudCursor") != 1)
            throw new InvalidOperationException("CX requires exactly one HUD cursor callback.");
    }

    // CX registers both the Vulkan device and its consumers in the same walk.
    // Forgetting just the device leaves Rust believing the old screen is live.
    internal static void ReleaseDevice()
    {
        if (AlloyDevice.VulkanMade == null) return;
        PassRegistry.Global.ContextLost();
        if (AlloyDevice.VulkanMade != null)
            throw new InvalidOperationException("CX did not release its Vulkan device.");
    }

    public void Dispose()
    {
        try { _compiler?.Dispose(); }
        finally
        {
            _compiler = null;
            _hooks?.Dispose();
            _hooks = null;
        }
    }
}
#endif
