using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static void DestroyCheckCamera(DbId camera) => DestroySceneCamera(camera);

    internal static unsafe void CheckWorldFollow(DbId camera, DbId scene, DbId target)
    {
        int c = camera.Index;
        DbId owner = SceneDb.CamObj[c];
        nint shell = SceneDb.CamFacade[c];
        nint placement = PlacementShell(scene, target);
        KindCheck(IsPlaceable(target) && ((delegate* unmanaged<nint, int>)GobSlot(placement, 33))(placement) == EngineLayout.GobKindPlaceable &&
            (SceneDb.ObjFlags[target.Index] & (ObjFlag.Static | ObjFlag.Placeable | ObjFlag.Creature)) ==
                (ObjFlag.Static | ObjFlag.Placeable), "static camera target");
        Console.WriteLine("CX kind static=9 creature=none");
        Vector3 start = DbCamera.PosOf(camera);
        Quaternion rotation = DbCamera.RotOf(camera);
        float Read(int slot) => ((delegate* unmanaged<nint, float>)CameraSlots.Table[slot])(shell);
        void Reject(Action action)
        {
            try { action(); }
            catch (InvalidOperationException) { return; }
            throw new InvalidDataException("Accepted invalid follow owner.");
        }
        Reject(() => WindowFollow.BindStandalone(camera, owner));
        Reject(() => WindowFollow.BindStandalone(default, target));
        for (int i = 0; i < 2; ++i)
        {
            WindowFollow.BindStandalone(camera, target);
            try
            {
                var b = WindowFollow.StandaloneFollow(camera);
                if (b.IsNull || !DbAnim.IsCameraFollow(b.Ptr) || DbCamera.BehaviorFollow(camera).Ptr != b.Ptr ||
                    ((delegate* unmanaged<nint, int, nint>)CameraSlots.Table[30])(shell, -1) != b.Ptr)
                    throw new InvalidDataException("Missing native CX camera follow.");
                Reject(() => WindowFollow.BindStandalone(camera, target));
                Reject(() => WindowFollow.StandaloneFollow(default));
                WindowFollow.ReleaseStandalone(default);
                b.Yaw = 28;
                b.YawImpulse = 5;
                b.Pitch = 55;
                b.PitchImpulse = 9;
                b.PitchClamp = 1;
                b.PitchMin[0] = b.PitchMin[1] = 51;
                b.Dist = 4;
                b.Focus = SceneDb.ObjPos[target.Index];
                if (Read(23) != 28 || Read(24) != 55 || Read(25) != 4)
                    throw new InvalidDataException("CX shell and solver read different camera fields.");
                AnimateScene(SceneDb.SceneFacade[scene.Index], .016f);
                Vector3 point = DbCamera.PosOf(camera);
                if (Read(23) != 33 || Read(24) != 51 || Read(25) != 4 ||
                    b.YawImpulse != 0 || b.PitchImpulse != 0 || !float.IsFinite(point.LengthSquared()) ||
                    point == start || MathF.Abs(Vector3.Distance(b.Focus, point) - 4) > .001f)
                    throw new InvalidDataException($"CX camera follow did not solve. Yaw={Read(23)}, pitch={Read(24)}, dist={Read(25)}, position={point}, focus={b.Focus}.");
            }
            finally
            {
                WindowFollow.ReleaseStandalone(camera);
                DbCamera.SetPosition(camera, start);
                DbCamera.SetOrientation(camera, rotation);
            }
            WindowFollow.ReleaseStandalone(camera);
            Reject(() => WindowFollow.StandaloneFollow(camera));
            if (DbAnim.Behavior(owner) != 0 || BehaviorSeam.Installed(owner) != 0 ||
                !SceneDb.CamFollow[c].IsNull || !DbCamera.BehaviorFollow(camera).IsNull || Read(23) != 0)
                throw new InvalidDataException("CX retained a retired camera follow.");
        }
        Console.WriteLine("CX camera follow owners=2 reader=matched solves=2 clamp=held sameScene=required release=clean");
    }

    internal static unsafe void CheckCameraMode(DbId camera, DbId scene, DbId player, DbId placement, Action present, bool reentry, ExtenderLog log, HookService hooks)
    {
        var callbacks = FrameRegistry.Global.Names(FramePhase.PostPresent).ToList();
        if (callbacks.Count(n => n == "CameraService") != 1 || callbacks.IndexOf("CameraService") >= callbacks.IndexOf("AimAssist") ||
            DbAnimCamera.FeelBefore != null || DbAnimCamera.FeelAfter != null || CameraService.Mode != -1 ||
            CameraWindow.cxrs_camera_window_register(FrameRegistry.Global.RustHandle) != 0)
            throw new InvalidDataException("Unpaired camera service or callbacks out of order.");

        var start = DbCamera.PosOf(camera);
        var rotation = DbCamera.RotOf(camera);
        float view = DbCamera.ViewAngleOf(camera);
        int writes = KnobFile.Writes;
        var fov = CameraModes.TopDown.Fov;
        var offset = CameraModes.TopDown.OffsetX;
        if (!KnobFile.Holding || fov.Enforced || offset.Enforced)
            throw new InvalidOperationException("Expected a private camera profile.");
        WindowFollow.BindStandalone(camera, player);
        try
        {
            if (!fov.Enforce("53") || !offset.Enforce("0.25"))
                throw new InvalidDataException("Missing top-down camera profile.");
            CameraWindow.StartStandalone(camera);
            nint address = WindowFollow.StandaloneFollow(camera).Ptr;
            CameraWindow.Inputs stale = default;
            try
            {
                DriveWindow.StartStandalone(camera);
                ref var input = ref CameraWindow.StandaloneInputs(camera);
                input.Controlled = input.Attached = player.Value;
                input.CreatureType = CameraService.CreatureType;
                input.Mode = 1;
                input.Position = SceneDb.ObjPos[player.Index];
                input.Orientation = Vector3.UnitY;
                input.Animation = 3; // The installed creature is running crun.
                var b = WindowFollow.StandaloneFollow(camera);
                b.Focus = input.Position;
                b.Yaw = 16; b.Pitch = 58; b.Dist = 5;
                b.YawImpulse = 4;
                int count = 0;
                void Tick(CameraService.Gate gate)
                {
                    ref var state = ref CameraWindow.StandaloneInputs(camera);
                    state.PredictYawImpulse = 3;
                    state.PredictPitchImpulse = -2;
                    AnimateScene(SceneDb.SceneFacade[scene.Index], .016f);
                    CameraWindow.StandaloneInputs(camera);
                    var report = RustHost.CameraReport();
                    if (CameraWindow.StandaloneSolves != ++count || report.Live == 0 || report.ProbeOk == 0 ||
                        report.Mode != state.Mode || report.Mode != CameraService.Mode || report.Gate != (byte)gate ||
                        state.PredictYawImpulse != 0 || state.PredictPitchImpulse != 0 ||
                        CameraService.Module() != 0 || CameraService.App() != 0)
                        throw new InvalidDataException($"CX camera expected {gate}, got {report.Gate}, mode={report.Mode}, live={report.Live}, probe={report.ProbeOk}, solves={CameraWindow.StandaloneSolves}.");
                }
                if (CameraWindow.cxrs_camera_window_edge(address, ref input, .016f, 0) != 0 ||
                    CameraWindow.cxrs_camera_window_edge(address, ref input, float.NaN, 1) != 0 ||
                    CameraWindow.cxrs_camera_window_edge(0, ref input, .016f, 1) != 0 ||
                    CameraWindow.cxrs_camera_window_unbind(address, 0, ref input.CameraFlags) != 0)
                    throw new InvalidDataException("Accepted out-of-order or invalid camera input.");

                Tick(CameraService.Gate.Active);
                var active = RustHost.CameraReport();
                string expected = "[knobs] " + CameraService.Report(active.Mode, active.OffsetOn != 0);
                if (KnobSurface.Report().Split('\n').Single(line => line.StartsWith("[knobs] camera:", StringComparison.Ordinal)) != expected)
                    throw new InvalidDataException("CX camera diagnostics differ from the active follow.");
                if (b.Yaw != 20 || b.YawImpulse != 0 || DbCamera.ViewAngleOf(camera) != 53 ||
                    DbCamera.PosOf(camera) == start || RustHost.CameraReport().OffsetOn == 0 || input.CameraFlags == 0)
                    throw new InvalidDataException($"CX camera profile not applied, yaw={b.Yaw}, fov={DbCamera.ViewAngleOf(camera)}, offset={RustHost.CameraReport().OffsetOn}, flags={input.CameraFlags}.");
                Exception? failure = null;
                byte detached = 1;
                var other = new System.Threading.Thread(() =>
                {
                    int flags = 0;
                    detached = CameraWindow.cxrs_camera_window_unbind(address, camera.Value, ref flags);
                    try { CameraWindow.ReleaseFollow(camera); }
                    catch (Exception e) { failure = e; }
                });
                other.Start();
                other.Join();
                if (detached != 0 || failure is not InvalidOperationException ||
                    WindowFollow.StandaloneFollow(camera).Ptr != address ||
                    DbAnimCamera.FeelBefore == null || DbAnimCamera.FeelAfter == null || CameraService.Mode != 1)
                    throw new InvalidDataException("Wrong-thread release lost the active CX camera.", failure);
                input.Dialog = 1;
                Tick(CameraService.Gate.Dialog);
                if (input.CameraFlags != 0) throw new InvalidDataException("CX retained its collision flag during a dialog.");
                input.Dialog = 0; input.CutsceneRate = 1;
                Tick(CameraService.Gate.Cutscene);
                input.CutsceneRate = 0; input.FindClearView = 1;
                Tick(CameraService.Gate.ClearView);
                input.FindClearView = 0; input.Attached = placement.Value;
                Tick(CameraService.Gate.Attached);
                input.Attached = player.Value;
                b.PitchClamp = 1; b.PitchMin[0] = b.PitchMin[1] = 51;
                Tick(CameraService.Gate.Locked);
                b.PitchClamp = 0;
                Tick(CameraService.Gate.Active);
                NWNAnalog.Upgrade.LoginCheck.Run(log, installed: true);
                CheckWindowPhoto(camera, Tick);
                NWNAnalog.Upgrade.ServerReceiverCheck.Camera(camera, Tick, log);
                CheckPhotoInput(camera, Tick, present, reentry, log, hooks);
                CheckWindowDrive(camera, Tick);
                stale = input;
            }
            finally
            {
                if (CameraWindow.StopStandalone(camera) != 0)
                    throw new InvalidDataException("CX retained its collision hold after release.");
            }
            if (CameraWindow.cxrs_camera_window_edge(address, ref stale, .016f, 1) != 0 ||
                CameraService.Mode != -1 || RustHost.CameraReport().Live != 0 ||
                RustHost.CameraDriveStats().Live != 0 || RustHost.CameraDriveStats().Held != 0 ||
                DbAnimCamera.FeelBefore != null || DbAnimCamera.FeelAfter != null)
                throw new InvalidDataException("Camera state survived release.");
        }
        finally
        {
            offset.Release();
            fov.Release();
            if (DbAnimCamera.FeelBefore == null && DbAnimCamera.FeelAfter == null)
                WindowFollow.ReleaseStandalone(camera);
            DbCamera.SetPosition(camera, start);
            DbCamera.SetOrientation(camera, rotation);
            DbCamera.SetViewAngle(camera, view);
        }
        if (KnobFile.Writes != writes) throw new InvalidDataException("Camera check persisted settings.");
        Console.WriteLine("CX camera service active=1 gates=dialog,cutscene,clear,attached,lock mode=1 fov=53 release=clean thread=refused stale=refused");
    }
}