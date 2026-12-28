using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Camera;
#if !NWNANALOG_STANDALONE
using CameraWindow = CX.Services.Camera.CameraService;
using DriveWindow = CX.Services.Camera.CameraDriveService;
#endif
#if NWNANALOG_STANDALONE
using FollowOwner = CX.Alloy.Db.WindowFollow;
#else
using FollowOwner = CX.Alloy.Db.DbAnimCamera;
#endif

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int AdvanceWorldFollow(int generation, double delta, long controlled, int geometry, Vector3* focus,
        uint attached, Vector3* orientation, int* state, int count, float* controls, int length, double fov,
#if NWNANALOG_STANDALONE
        long nativeLifetime, long knownLifetime,
#endif
        int* receipt, float* pose)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (focus == null || orientation == null || state == null || controls == null ||
                count != 12 || length != 26 || receipt == null || pose == null || !(fov > 0 && fov < 180) ||
                !float.IsFinite(orientation->LengthSquared()) || controlled < -1 || controlled > uint.MaxValue)
                throw new InvalidDataException("Invalid live CX camera arguments.");
            for (int i = 0; i < length; ++i)
                if (!float.IsFinite(controls[i])) throw new InvalidDataException("Invalid CX camera control " + i);
            area.AdvanceWorldFollow((float)delta, controlled, geometry, *focus, attached, *orientation,
                new(state, count), new(controls, length), (float)fov,
#if NWNANALOG_STANDALONE
                (nativeLifetime, knownLifetime),
#endif
                new(receipt, 7), new(pose, 16));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

#if NWNANALOG_STANDALONE
    [UnmanagedCallersOnly]
    public static int ReleaseWorldFollow(int generation, uint player, long nativeLifetime, long knownLifetime)
    {
        try
        {
            CurrentArea(generation, 0).ReleaseControlledFollow(player, (nativeLifetime, knownLifetime));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
#endif
}

internal sealed partial class LiveArea
{
    private DbId _followTarget;
    private uint _followPlayer;
    private float _followFov;

#if NWNANALOG_STANDALONE
    private (long Native, long Known) _followLifetime;

    internal void ReleaseControlledFollow(uint player, (long Native, long Known) lifetime)
    {
        if (_followTarget.IsNull || _followPlayer != player || _followLifetime != lifetime)
            throw new InvalidOperationException("Stale CX camera owner.");
        ReleaseCameraFollow();
    }
#endif

    private void ReleaseCameraFollow()
    {
        if (_followTarget.IsNull) return;
        try { LiveClient.ReleaseFlight(); }
        finally
        {
#if NWNANALOG_STANDALONE
            RetireFollow();
#else
            try { DriveWindow.StopStandalone(); }
            finally { RetireFollow(); }
#endif
        }
    }

    private void RetireFollow()
    {
        _cameraReady = CameraPresented = false;
#if NWNANALOG_STANDALONE
        CameraWindow.ReleaseFollow(Camera);
#else
        CameraWindow.StopStandalone(Camera);
        FollowOwner.ReleaseStandalone(Camera);
#endif
        _followTarget = default;
        _followPlayer = 0;
#if NWNANALOG_STANDALONE
        _followLifetime = default;
#endif
    }

    private DbId FollowObject(uint id)
    {
        if (_actors.TryGetValue(id, out var actor) && actor.Posed && !actor.IsItem) return actor.Root;
        if (!_props.TryGetValue(id, out DbId obj) || _unposed.Contains(obj) || !_placeables.Contains(obj))
            return default;
        RequirePlacementShell(obj, id);
        return obj;
    }

    // Follow and outline claims refer to the same placement. The owning
    // static cell or ObjectSlots releases the shell with the scene record.
    private nint RequirePlacementShell(DbId obj, uint id)
    {
        if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene)
            throw new InvalidOperationException($"Stale placement {id}.");
        return PlacementShell(Scene, obj);
    }

    internal void AdvanceWorldFollow(float delta, long controlled, int geometry, Vector3 focus, uint attached,
        Vector3 orientation, ReadOnlySpan<int> state, ReadOnlySpan<float> controls, float fov,
#if NWNANALOG_STANDALONE
        (long Native, long Known) lifetime,
#endif
        Span<int> receipt, Span<float> pose)
    {
        if (state[0] is < 0 or > 2 || (uint)(state[1] | state[2] | state[3] | state[6] | state[9] | state[10]) > 1 ||
            state[5] is < short.MinValue or > ushort.MaxValue)
            throw new InvalidDataException("Invalid live CX camera state.");
        receipt.Clear();
        pose.Clear();
        _cameraReady = CameraPresented = false;
        DbId target = controlled < 0 ? default : FollowObject(attached);
        bool changed = _followTarget != target || controlled != _followPlayer;
#if NWNANALOG_STANDALONE
        changed |= _followLifetime != lifetime;
#endif
        if (changed) ReleaseCameraFollow();
        // New bodies carry this tick's accepted animation sample. They are admitted
        // AFTER the walk. Never draw until the next scheduled walk solves the camera.
        if (target.IsNull || !_actors.TryGetValue((uint)controlled, out var player) || !player.Posed)
        {
            ReleaseCameraFollow();
            AdvanceWorldScene(delta, controlled, geometry, focus, true);
            return;
        }
        if (state[4] != 5 || player.IsItem) throw new InvalidDataException("Missing camera player.");
        bool entering = _followTarget.IsNull;
        if (entering)
        {
            FollowOwner.BindStandalone(Camera, target);
            try { CameraWindow.StartStandalone(Camera); }
            catch
            {
                FollowOwner.ReleaseStandalone(Camera);
                throw;
            }
            _followTarget = target;
            _followPlayer = (uint)controlled;
#if NWNANALOG_STANDALONE
            _followLifetime = lifetime;
#endif
            try { DriveWindow.StartStandalone(Camera); }
            catch
            {
                RetireFollow();
                throw;
            }
        }
        ref var s = ref CameraWindow.StandaloneInputs(Camera);
        s.Controlled = (uint)controlled;
        s.Attached = attached;
        s.Mode = state[0]; s.Dialog = state[1]; s.CutsceneRate = state[2];
        s.FindClearView = state[3]; s.CreatureType = state[4]; s.Animation = unchecked((short)state[5]);
        s.Combat = state[6];
        // A replacement owner cannot inherit a collision bit held by the
        // previous rig. Retain authoritative flags even during a local hold.
        s.CameraFlags = entering ? state[11] : state[7];
        s.ChaseSuppressed = state[8];
        s.ChaseWasIdle = state[9];
        s.Position = focus;
        s.Orientation = orientation;
        s.PredictYawImpulse = controls[21];
        s.PredictPitchImpulse = controls[22];

        var follow = FollowOwner.StandaloneFollow(Camera);
        // Only admission or a changed gameplay value (e.g. a server camera
        // command) writes an axis. CX retains the integrated values.
        if (s.FindClearView != 0) follow.Yaw = RustHost.HeadTrackYawOf(SceneDb.ObjRot[target.Index]);
        else if (entering || follow.Yaw != controls[0]) follow.Yaw = controls[0];
        if (entering || follow.Pitch != controls[1]) follow.Pitch = controls[1];
        if (entering || follow.Dist != controls[2]) follow.Dist = controls[2];
        follow.Lag = controls[3];
        follow.Offset = new(controls[4], controls[5], controls[6]);
        follow.YawVel = controls[7]; follow.PitchVel = controls[8]; follow.ZoomVel = controls[9];
        follow.YawImpulse = controls[10]; follow.PitchImpulse = controls[11];
        follow.YawClamp = controls[12]; follow.YawMin[0] = controls[13]; follow.YawMin[1] = controls[14];
        follow.PitchClamp = controls[15]; follow.PitchMin[0] = controls[16]; follow.PitchMin[1] = controls[17];
        follow.DistClamp = controls[18]; follow.DistMin[0] = controls[19]; follow.DistMin[1] = controls[20];
        if (entering) follow.Focus = new(controls[23], controls[24], controls[25]);
        if (entering || _followFov != fov)
        {
            DbCamera.SetViewAngle(Camera, fov);
            _followFov = fov;
        }
        int before = CameraWindow.StandaloneSolves;
        AdvanceWorldScene(delta, controlled, geometry, focus, true);
        CameraWindow.StandaloneInputs(Camera);
        var report = RustHost.CameraReport();
        if (CameraWindow.StandaloneSolves != before + 1 || report.Live == 0 || report.ProbeOk == 0 || CameraService.Mode != s.Mode)
            throw new InvalidOperationException($"CX world camera did not solve once, solves={CameraWindow.StandaloneSolves - before}, mode={CameraService.Mode}, gate={report.Gate}.");
        Vector3 p = DbCamera.PosOf(Camera);
        Quaternion q = DbCamera.RotOf(Camera);
        float angle = DbCamera.ViewAngleOf(Camera);
        if (!float.IsFinite(p.LengthSquared()) || !float.IsFinite(q.LengthSquared()) ||
            MathF.Abs(q.LengthSquared() - 1f) > .001f || !(angle > 0 && angle < 180))
            throw new InvalidDataException("Invalid CX follow result.");
        receipt[0] = 1; receipt[1] = CameraService.Mode; receipt[2] = report.Gate;
        receipt[3] = s.CameraFlags; receipt[4] = s.ChaseSuppressed; receipt[5] = s.ChaseWasIdle;
        receipt[6] = CameraWindow.StandaloneSolves;
        pose[0] = p.X; pose[1] = p.Y; pose[2] = p.Z;
        pose[3] = q.W; pose[4] = q.X; pose[5] = q.Y; pose[6] = q.Z; pose[7] = angle;
        pose[8] = follow.Focus.X; pose[9] = follow.Focus.Y; pose[10] = follow.Focus.Z;
        pose[11] = follow.Yaw; pose[12] = follow.Pitch; pose[13] = follow.Dist;
        pose[14] = s.PredictYawImpulse; pose[15] = s.PredictPitchImpulse;
        if (state[10] != 0) AlloyRenderer.CameraCut();
        _cameraReady = true;
    }
}
