#if NWNANALOG_STANDALONE
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace CX.Services.Anim;

internal readonly record struct StandalonePoseActor(
    DbId Owner, int Appearance, int Animation, float WalkRate, float RunRate, int WaypointCount,
    bool Driving, bool PathFromServer, float SpecialWalk, float SpeedFactor, uint StepMs,
    float DesiredX, float DesiredY, uint CorrectionMs);

internal interface IStandalonePoseSource
{
    DbId Scene { get; }
    DbId Player { get; }
    int CreatureCount { get; }
    bool TryActor(DbId obj, out StandalonePoseActor actor);
    void Footfall(DbId body);
}

// Session-bound facts only. CX installs the actual before/after callbacks
// through PoseService.Initialize and owns the active pose and ground queries.
internal static unsafe class PoseInputs
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Actor
    {
        internal nint Owner;
        internal int Appearance, Animation;
        internal float WalkRate, RunRate;
        internal int WaypointCount;
        internal uint Driving, PathFromServer;
        internal float SpecialWalk, SpeedFactor;
        internal uint StepMs;
        internal float DesiredX, DesiredY;
        internal uint CorrectionMs;
        internal float FadeAlpha;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_pose_bind_world(nint world, nuint size,
        delegate* unmanaged[Cdecl]<nint, Actor*, byte> actor,
        delegate* unmanaged[Cdecl]<int*, nint> player,
        delegate* unmanaged[Cdecl]<nint, void> footfall);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_pose_retire_model(nint world, nint gob);

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_pose_unbind_world(nint world);

    private static IStandalonePoseSource? _source;
    private static DbId _scene;
    private static nint _world;
    private static Exception? _failure;
    private static bool _reported;

    internal static void Attach(ExtenderLog log, HookService hooks, IStandalonePoseSource source)
    {
        ArgumentNullException.ThrowIfNull(source);
        if (_source != null || RustHost.AnimPoseArmed() || RustHost.AnimSceneRayArmed() ||
            DbAnim.PoseBefore != null || DbAnim.PoseAfter != null)
            throw new InvalidOperationException("Pose service already active.");
        var scene = source.Scene;
        if (!CX.Alloy.Renderer.On || !SceneDb.Scenes.Valid(scene) || scene != DbScene.World())
            throw new InvalidOperationException("Pose service requires the live CX world.");
        nint shell = SceneDb.SceneFacade[scene.Index];
        if (shell == 0 || Facade.SceneId(shell) != scene ||
            cxrs_pose_bind_world(shell, (nuint)sizeof(Actor), &ReadActor, &ReadPlayer, &Footfall) == 0)
            throw new InvalidOperationException("CX rejected the pose input owner.");
        _source = source;
        _scene = scene;
        _world = shell;
        try
        {
            new PoseService().Initialize(log, hooks);
            if (!RustHost.AnimPoseArmed() || !PoseRig.Db || DbAnim.PoseBefore == null ||
                DbAnim.PoseAfter == null || RustHost.AnimSceneRayWorldScene() != shell)
                throw new InvalidOperationException("CX refused the active pose world.");
        }
        catch { Release(source); throw; }
    }

    internal static void Retire(DbId id)
    {
        nint shell = Facade.ObjectShell(id);
        if (_source == null || shell == 0 || Facade.ObjectId(shell) != id ||
            cxrs_pose_retire_model(_world, shell) == 0)
            throw new InvalidOperationException("Cannot retire a stale pose model.");
    }

    internal static void Release(IStandalonePoseSource source)
    {
        if (!ReferenceEquals(_source, source) || _source == null)
            throw new InvalidOperationException("Foreign pose release.");
        if (cxrs_pose_unbind_world(_world) == 0)
            throw new InvalidOperationException("CX refused pose release.");
        DbAnim.PoseBefore = null;
        DbAnim.PoseAfter = null;
        RustHost.AnimSceneRaySetDb(false, 0, 0, 0);
        RustHost.AnimRigSetDb(false, 0, 0);
        PoseRig.TakeWrote();
        PoseRig.Db = false;
        _source = null;
        _scene = default;
        _world = 0;
        var failure = _reported ? null : _failure;
        _failure = null;
        _reported = false;
        if (failure != null) throw new InvalidOperationException("Pose input failed.", failure);
    }

    internal static void Check()
    {
        if (_failure == null) return;
        _reported = true;
        throw new InvalidOperationException("Pose input failed.", _failure);
    }

    internal static bool Live(DbId id) =>
        _source != null && SceneDb.Scenes.Valid(_scene) && SceneDb.Objects.Valid(id) &&
        SceneDb.ObjScene[id.Index] == _scene && Facade.ObjectShell(id) != 0;

    private static nint Creature(DbId id) =>
        Live(id) && (SceneDb.ObjFlags[id.Index] & ObjFlag.Creature) != 0 ? Facade.ObjectShell(id) : 0;

    // Both the managed step and the Rust callbacks consult the live registry.
    // It is removed before the corresponding native model is released.
    private static nint ReadOwner(DbId id, out StandalonePoseActor actor)
    {
        actor = default;
        if (_source == null || _failure != null || !Live(id)) return 0;
        try { return _source.TryActor(id, out actor) ? Creature(actor.Owner) : 0; }
        catch (Exception e) { _failure ??= e; return 0; }
    }

    internal static DbId RegisteredWearer(DbId id) =>
        ReadOwner(id, out var actor) != 0 && actor.Owner != id ? actor.Owner : default;

    // No exception may cross a native callback. The host checks after animation.
    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static byte ReadActor(nint shell, Actor* result)
    {
        if (result == null || shell == 0 || _source == null || _failure != null) return 0;
        try
        {
            var id = Facade.ObjectId(shell);
            var owner = ReadOwner(id, out var a);
            if (owner == 0) return 0;
            *result = new Actor {
                Owner = owner, Appearance = a.Appearance, Animation = a.Animation,
                WalkRate = a.WalkRate, RunRate = a.RunRate, WaypointCount = a.WaypointCount,
                Driving = a.Driving ? 1u : 0, PathFromServer = a.PathFromServer ? 1u : 0,
                SpecialWalk = a.SpecialWalk, SpeedFactor = a.SpeedFactor, StepMs = a.StepMs,
                DesiredX = a.DesiredX, DesiredY = a.DesiredY, CorrectionMs = a.CorrectionMs,
                FadeAlpha = SceneDb.ObjTint[id.Index].W
            };
            return 1;
        }
        catch (Exception e) { _failure ??= e; return 0; }
    }

    // The render pass and pose service share the controlled model even
    // while the server attaches the camera to another object.
    internal static nint PlayerModel => _source is { } source ? Creature(source.Player) : 0;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static nint ReadPlayer(int* count)
    {
        if (_source == null || _failure != null || count == null) return 0;
        try
        {
            *count = _source.CreatureCount;
            return PlayerModel;
        }
        catch (Exception e) { _failure ??= e; return 0; }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static void Footfall(nint shell)
    {
        if (_source == null || _failure != null || shell == 0) return;
        try
        {
            var id = Facade.ObjectId(shell);
            if (Creature(id) == shell) _source.Footfall(id);
        }
        catch (Exception e) { _failure ??= e; }
    }
}
#endif
