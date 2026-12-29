#if NWNANALOG_STANDALONE
using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;
using CX.Framework;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

// The window supplies the player and module fields. Both CX solvers use
// the same native CAurBehaviorCameraFollow, right through the scene walk.
internal static unsafe class CameraWindow
{
    [StructLayout(LayoutKind.Sequential)]
    internal struct Inputs
    {
        internal uint Camera, WorldCamera, Controlled, Attached;
        internal int Mode, Dialog;
        internal float CutsceneRate;
        internal int FindClearView, CreatureType, Animation, Combat;
        internal Vector3 Position, Orientation;
        internal int ChaseSuppressed, ChaseWasIdle, CameraFlags;
        internal float PredictYawImpulse, PredictPitchImpulse;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_camera_window_register(nint frames);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_camera_window_bind(nint follow, nint shell, nint target, uint camera);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_camera_window_edge(nint follow, ref Inputs inputs, float delta, byte before);
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    internal static extern byte cxrs_camera_window_unbind(nint follow, uint camera, ref int flags);

    private static Inputs _inputs;
    private static nint _record;
    private static Exception? _error;
    private static bool _pending;
    internal static int StandaloneSolves { get; private set; }

    private static bool _reportRegistered;

    internal static void Register(ExtenderLog log, HookService hooks)
    {
        // CX declares the settings, configures its callbacks and runs its
        // guarded checks. Without nwmain it returns before binding a camera.
        new CameraService().Initialize(log, hooks);
        if (sizeof(Inputs) != 88 || cxrs_camera_window_register(FrameRegistry.Global.RustHandle) != 1)
            throw new InvalidOperationException("CX refused the native camera service.");

        // Notes live for the process. Fetch the current mode on every report.
        if (!_reportRegistered)
        {
            KnobSurface.Note(static () =>
            {
                var report = RustHost.CameraReport();
                return CameraService.Report(report.Mode, report.OffsetOn != 0);
            });
            _reportRegistered = true;
        }
    }

    internal static void StartStandalone(DbId camera)
    {
        if (_record != 0 || DbAnimCamera.FeelBefore != null || DbAnimCamera.FeelAfter != null ||
            !FrameRegistry.Global.Sealed || !FrameRegistry.Global.Names(FramePhase.PostPresent).Contains("CameraService") ||
            WorldShaderInputs.CameraOwner is not { } owner || owner.Id != camera)
            throw new InvalidOperationException("No available CX camera service for this world.");
        var follow = WindowFollow.StandaloneFollow(camera);
        if (cxrs_camera_window_bind(follow.Ptr, SceneDb.CamFacade[camera.Index],
                new CAurBehavior(follow.Ptr).Target.Ptr, camera.Value) != 1)
            throw new InvalidOperationException("CX refused the window follow camera.");
        _inputs = new Inputs { Camera = camera.Value, WorldCamera = owner.Id.Value };
        _record = follow.Ptr;
        _error = null;
        _pending = false;
        StandaloneSolves = 0;
        DbAnimCamera.FeelBefore = &Before;
        DbAnimCamera.FeelAfter = &After;
    }

    internal static ref Inputs StandaloneInputs(DbId camera)
    {
        if (_error != null) throw new InvalidOperationException("CX camera edge failed.", _error);
        if (_record == 0 || camera.Value != _inputs.Camera || WindowFollow.StandaloneFollow(camera).Ptr != _record ||
            WorldShaderInputs.CameraOwner is not { } owner || owner.Id != camera)
            throw new InvalidOperationException("Stale CX camera window.");
        return ref _inputs;
    }

    private static void Before(nint follow, float dt) => Edge(follow, dt, true);
    private static void After(nint follow, float dt) => Edge(follow, dt, false);

    // SceneSlots.Table[5] is unmanaged. Pass exceptions back to the window
    // only after the scene walk returns.
    private static void Edge(nint follow, float dt, bool before)
    {
        if (_error != null) return;
        try
        {
            ref var input = ref StandaloneInputs(new DbId(_inputs.Camera));
            if (follow != _record || _pending == before ||
                cxrs_camera_window_edge(follow, ref input, dt, (byte)(before ? 1 : 0)) != 1)
                throw new InvalidOperationException($"CX rejected the {(before ? "before" : "after")} edge.");
            _pending = before;
            if (!before) ++StandaloneSolves;
        }
        catch (Exception ex) { _error = ex; }
    }

    // Rust retains the native allocation on a refused unbind. Only the
    // owning thread can detach both readers before freeing the follow.
    internal static void ReleaseFollow(DbId camera)
    {
        StopStandalone(camera);
        WindowFollow.ReleaseStandalone(camera);
    }

    internal static int StopStandalone(DbId camera)
    {
        PhotoWindow.StopStandalone(camera);
        DriveWindow.StopStandalone(camera);
        if (_record == 0 || _inputs.Camera != camera.Value ||
            cxrs_camera_window_unbind(_record, camera.Value, ref _inputs.CameraFlags) != 1)
            throw new InvalidOperationException("CX refused camera window release.");
        DbAnimCamera.FeelBefore = null;
        DbAnimCamera.FeelAfter = null;
        int flags = _inputs.CameraFlags;
        _record = 0;
        _inputs = default;
        _pending = false;
        _error = null;
        StandaloneSolves = 0;
        return flags;
    }
}
#endif