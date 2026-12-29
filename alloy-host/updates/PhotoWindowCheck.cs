using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe void CheckWindowPhoto(DbId camera, Action<CameraService.Gate> tick)
    {
        static void Check(bool pass, string detail)
        {
            if (!pass) throw new InvalidDataException("CX photo " + detail);
        }
        static Vector3 Point(RustFreeCamStats s) => new(s.PosX, s.PosY, s.PosZ);

        ref var world = ref CameraWindow.StandaloneInputs(camera);
        var input = new PhotoWindow.Inputs
        {
            Camera = camera.Value, Controlled = world.Controlled, CreatureType = world.CreatureType,
            Position = world.Position, Combat = world.Combat, HudVisible = 1, ServerMax = -1
        };
        var commands = CommandRegistry.Global;
        var drive = CameraModes.TopDown.Drive;
        Check(!General.Commands.Enforced && !PhotoMode.Fov.Enforced && !drive.Enforced &&
            RustHost.FreeCamStats().Armed == 0 && PhotoWindow.TakeHud() == -1, "dirty profile or state.");
        try
        {
            Check(General.Commands.Enforce("1") && PhotoMode.Fov.Enforce("63") && drive.Enforce("1"), "settings.");
            // The native flight bridge rejects a malformed HUD bit before taking
            // the camera. Only a new binding should be unwound on this refusal.
            void RejectHud()
            {
                var invalid = input;
                invalid.HudVisible = 2;
                try
                {
                    PhotoWindow.Sync(camera, invalid);
                    throw new InvalidDataException("Photo Mode accepted an invalid HUD bit.");
                }
                catch (InvalidOperationException e) when (e.Message == "CX refused the active Photo Mode camera inputs.") { }
            }
            RejectHud();
            Check(PhotoWindow.Camera.IsNull && PhotoPanel.WindowSkin.ReleasedForCheck &&
                RustHost.FreeCamStats().Armed == 0, "refused startup retained a skin or camera.");
            PhotoWindow.Sync(camera, input);
            RejectHud();
            Check(PhotoWindow.Matches(camera, input.Controlled) && !PhotoPanel.WindowSkin.ReleasedForCheck,
                "refused update released the admitted camera skin.");
            Console.WriteLine("CX photo catalog admission=rolled-back refresh=retained");
            var start = RustHost.FreeCamStats();
            Check(start.Armed == 1 && start.Active == 0 && commands.TryDispatch("/pm somebody hello", out var reply) &&
                reply?.Contains("nothing was sent") == true && !RustHost.FreeCamActive, "private message safety.");
            Check(commands.TryDispatch("/photomode", out _) && RustHost.PhotoPanelShown && PhotoWindow.TakeHud() == 0,
                "camera command or HUD capture.");
            var entry = RustHost.FreeCamStats();
            Check(entry.Active == 1 && entry.Entries == start.Entries + 1 && entry.Fov == 63, "entry.");
            int flags = world.CameraFlags;
            Check(CameraWindow.cxrs_camera_window_unbind(WindowFollow.StandaloneFollow(camera).Ptr,
                camera.Value, ref flags) == 0, "detached borrowed camera.");
            byte result = 1;
            var other = new System.Threading.Thread(() => result = PhotoWindow.cxrs_photo_window_stop(camera.Value));
            other.Start();
            other.Join();
            Check(result == 0 && PhotoWindow.cxrs_photo_window_stop(0) == 0 && RustHost.FreeCamActive, "wrong owner.");
            Check(PhotoWindow.cxrs_photo_window_sync(in input, &PhotoWindow.SetHud, null) == 0, "missing view reader.");
            var invalid = input;
            invalid.Controlled ^= 1;
            Check(PhotoWindow.cxrs_photo_window_sync(in invalid, &PhotoWindow.SetHud, &PhotoWindow.ReadView) == 0, "replaced the player.");
            invalid = input;
            invalid.ServerMax = float.NaN;
            Check(PhotoWindow.cxrs_photo_window_sync(in invalid, &PhotoWindow.SetHud, &PhotoWindow.ReadView) == 0, "nonfinite server limit.");
            invalid = input;
            invalid.Walk = 2;
            Check(PhotoWindow.cxrs_photo_window_sync(in invalid, &PhotoWindow.SetHud, &PhotoWindow.ReadView) == 0, "invalid held key.");

            input.HudVisible = 0;
            input.Forward = input.TurnRight = 1;
            PhotoWindow.Sync(camera, input);
            world.ChaseSuppressed = 0;
            world.ChaseWasIdle = 1;
            tick(CameraService.Gate.Active);
            var moved = RustHost.FreeCamStats();
            Check(moved.Active == 1 && moved.Yaw != entry.Yaw && Point(moved) != Point(entry) &&
                Vector3.Distance(Point(moved), DbCamera.PosOf(camera)) < .001f &&
                DbCamera.ViewAngleOf(camera) == 63 && world.ChaseSuppressed == 1 && world.ChaseWasIdle == 0,
                $"scene motion {Point(entry)} -> {Point(moved)} scene={DbCamera.PosOf(camera)} fov={DbCamera.ViewAngleOf(camera)}.");
            var stale = new System.Threading.Thread(() => result = RustHost.FreeCamToggle().Outcome);
            stale.Start();
            stale.Join();
            Check(result == 2 && RustHost.FreeCamActive && PhotoWindow.TakeHud() == -1 &&
                DbCamera.ViewAngleOf(camera) == 63, $"off-thread toggle outcome={result} active={RustHost.FreeCamActive}.");
            var step = new DriveWindow.WindowDrive { Forward = 1, DriveEnabled = 1, AiFlags = 2, CreatureType = world.CreatureType };
            DriveWindow.BeforeStandalone(camera, ref step);
            var blocked = DriveWindow.AfterStandalone(step.Ticket, 0);
            Check(step.Why == 10 && step.Active == 0 && blocked.Sends == 0, $"drive during flight reason={step.Why}.");
            input.Forward = input.TurnRight = 0;
            input.Walk = 1;
            PhotoWindow.Sync(camera, input);
            tick(CameraService.Gate.Active);
            Check(Point(RustHost.FreeCamStats()) != Point(moved), "walk did not move the camera.");
            input.Walk = 0;
            input.ServerMax = 1;
            PhotoWindow.Sync(camera, input);
            tick(CameraService.Gate.Active);
            var held = RustHost.FreeCamStats();
            Check(held.Leashed == 1 && held.LeashHits == start.LeashHits + 1 && held.LeashR == 1 &&
                MathF.Abs(Vector3.Distance(input.Position, DbCamera.PosOf(camera)) - 1) < .001f, "server camera limit.");
            Check(commands.TryDispatch("/pm", out _) && !RustHost.FreeCamActive && !RustHost.PhotoPanelShown &&
                PhotoWindow.TakeHud() == 1 && DbCamera.ViewAngleOf(camera) == 53, "command release.");
            tick(CameraService.Gate.Active);

            input.ServerMax = -1;
            input.HudVisible = 0;
            PhotoWindow.Sync(camera, input);
            var again = RustHost.FreeCamToggle();
            Check(again.Outcome == 1 && again.LeashR == PhotoMode.Leash.V && PhotoWindow.TakeHud() == -1, "hidden HUD entry.");
            input.Combat = world.Combat = 1;
            PhotoWindow.Sync(camera, input);
            tick(CameraService.Gate.Active);
            Check(!RustHost.FreeCamActive && PhotoWindow.TakeHud() == -1 &&
                RustHost.FreeCamToggle() is { Outcome: 2, RefusalKind: 4 }, "combat exit or refusal.");
            input.Combat = world.Combat = 0;
            input.HudVisible = 1;
            PhotoWindow.Sync(camera, input);
            Check(RustHost.FreeCamToggle().Outcome == 1 && PhotoWindow.TakeHud() == 0, "re-entry.");
            tick(CameraService.Gate.Active);
            var entries = RustHost.FreeCamStats().Entries;
            PhotoWindow.StopStandalone(camera);
            Check(!RustHost.FreeCamActive && RustHost.FreeCamStats().Armed == 0 &&
                RustHost.FreeCamToggle() is { Outcome: 2, RefusalKind: 0 } &&
                PhotoWindow.TakeHud() == 1 && DbCamera.ViewAngleOf(camera) == 53, "active release.");
            PhotoWindow.Sync(camera, input);
            var rebound = RustHost.FreeCamStats();
            Check(rebound is { Armed: 1, Active: 0 } && rebound.Entries == entries &&
                PhotoWindow.TakeHud() == -1, "rebind.");
            tick(CameraService.Gate.Active);
            Check(RustHost.FreeCamToggle().Outcome == 1 && RustHost.FreeCamStats().Entries == entries + 1 &&
                PhotoWindow.TakeHud() == 0, "HUD rebind.");
            PhotoWindow.StopStandalone(camera);
            // The old window closed without polling its final release.
            input.HudVisible = 0;
            PhotoWindow.Sync(camera, input);
            Check(PhotoWindow.TakeHud() == -1, "old HUD request reached a new owner.");
        }
        finally
        {
            PhotoWindow.StopStandalone(camera);
            drive.Release();
            PhotoMode.Fov.Release();
            General.Commands.Release();
        }
        Console.WriteLine("CX photo commands=both motion=scene walk=1 drive=blocked server=clamped combat=refused,exit fov=restored hud=preserved rebind=clean thread=refused");
    }
}