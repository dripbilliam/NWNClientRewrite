using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Same player and solved camera, first with a one-shot selection and
    // then a real persistent TabTarget lock. Exercise both drive permission
    // inputs. These are previews with no network send or heading receipt.
    private static void CheckTargetDrive(DbId camera, int flags, uint target, bool locked)
    {
        var profile = CameraModes.TopDown;
        if (profile.Drive.Enforced || profile.Face.Enforced || profile.SideRun.Enforced ||
            TabTargetService.Lock != target || TabTargetService.LockedOn != locked)
            throw new InvalidDataException("Unexpected CX drive target or mode.");

        DriveWindow.WindowDrive Preview(int enabled, int turn, int strafe, int reason)
        {
            ref var world = ref CameraWindow.StandaloneInputs(camera);
            var step = new DriveWindow.WindowDrive
            {
                CreatureType = world.CreatureType, AiFlags = flags, DriveEnabled = enabled,
                ChaseSuppressed = world.ChaseSuppressed, ChaseWasIdle = world.ChaseWasIdle,
                TurnLeft = turn, StrafeLeft = strafe
            };
            DriveWindow.BeforeStandalone(camera, ref step);
            var reply = DriveWindow.AfterStandalone(step.Ticket, 0);
            if (step.Why != reason || reply.Why != reason || reply.Sends != 0 ||
                TabTargetService.Lock != target || TabTargetService.LockedOn != locked)
                throw new InvalidDataException($"CX drive lock={locked} expected {reason} got {step.Why}, sends={reply.Sends}.");
            return step;
        }
        try
        {
            if (!profile.Drive.Enforce("0")) throw new InvalidDataException("CX refused drive-off settings.");
            var denied = Preview(0, 1, 0, 4);
            var allowed = Preview(1, 1, 0, 4);
            if (denied.TurnLeft != 1 || allowed.TurnLeft != 1 || denied.Active != 0 || allowed.Active != 0)
                throw new InvalidDataException("CX changed the stock drive-off slots.");
            if (DriveWindow.Permitted(denied.CreatureType, denied.AiFlags, denied.DriveEnabled) ||
                !DriveWindow.Permitted(allowed.CreatureType, allowed.AiFlags, allowed.DriveEnabled) ||
                DriveWindow.Permitted(allowed.CreatureType, 0, 1) || DriveWindow.Permitted(9, flags, 1))
                throw new InvalidDataException("CX drive permission disagreed with the creature inputs.");
            if (DriveWindow.cxrs_drive_wire_direction(-1, out _) != 0 ||
                DriveWindow.cxrs_drive_wire_direction(3600, out _) != 0)
                throw new InvalidDataException("CX accepted a bearing outside the wire range.");
            for (int value = 0; value < 3600; ++value)
            {
                if (DriveWindow.cxrs_drive_wire_direction(value, out var vector) != 1 ||
                    DriveWindow.WireBearing(new Vector3(vector, 0), out var facing) != value || facing != vector)
                    throw new InvalidDataException($"CX wire round trip failed at {value}.");
            }
            Console.WriteLine($"CX stock drive permission off={denied.Why}/{allowed.Why} keys={denied.TurnLeft}/{allowed.TurnLeft} active={denied.Active}/{allowed.Active}");
            profile.Drive.Release();
            if (!profile.Drive.Enforce("1") || !profile.Face.Enforce("1") || !profile.SideRun.Enforce("0"))
                throw new InvalidDataException("CX refused target drive settings.");
            Preview(0, 1, 0, 8);
            var turn = Preview(1, 1, 0, locked ? 0 : 12);
            var release = Preview(1, 0, 0, 1);
            var side = Preview(1, 0, 1, 0);
            var idle = Preview(1, 0, 0, 1);
            if (turn.TurnLeft != 0 || turn.TurnAxis != (locked ? 0 : 1) ||
                turn.Forward != (locked ? 1 : 0) || release.Abort != (locked ? 1 : 0) ||
                side.Forward != (locked ? 1 : 0) || side.StrafeLeft != (locked ? 0 : 1) ||
                side.ChaseSuppressed != 1 || side.ChaseWasIdle != 0 ||
                idle.Abort != 0 || idle.TurnAxis != 0 || RustHost.CameraDriveStats().Held != 0)
                throw new InvalidDataException($"CX drive lock={locked} turn={turn.TurnAxis}/{turn.Forward} side={side.StrafeLeft}/{side.Forward} abort={release.Abort}/{idle.Abort}.");
            if (DriveWindow.WireBearing(side.Facing, out var xy) != side.Tenths ||
                new Vector3(xy, 0) != side.Facing)
                throw new InvalidDataException("CX sender disagreed with the active drive heading.");
            Console.WriteLine($"CX drive wire locked={locked} permission=0,1 ai=denied kind=denied range=refused roundtrip=3600 side=matched");
            Console.WriteLine($"CX target drive locked={locked} turn={turn.TurnAxis} run={turn.Forward} strafe={side.StrafeLeft} abort={release.Abort} denied=8 preview=unsent");
        }
        finally
        {
            profile.SideRun.Release();
            profile.Face.Release();
            profile.Drive.Release();
        }
    }

    // Exercise the installed world's real follow and native steering. Receipts
    // exercise sender boundaries without issuing movement on a public server.
    private static unsafe void CheckWindowDrive(DbId camera, Action<CameraService.Gate> tick)
    {
        var profile = CameraModes.TopDown;
        if (profile.Drive.Enforced || profile.Face.Enforced || profile.SideRun.Enforced || profile.Turn.Enforced)
            throw new InvalidDataException("Expected private drive settings.");
        static void Check(bool pass, string detail)
        {
            if (!pass) throw new InvalidDataException("CX drive " + detail);
        }

        ref var world = ref CameraWindow.StandaloneInputs(camera);
        var idle = new DriveWindow.WindowDrive { CreatureType = world.CreatureType, AiFlags = 2, DriveEnabled = 1 };
        var forward = idle;
        forward.Forward = 1;
        DriveWindow.WindowDrive Begin(DriveWindow.WindowDrive input, int expected)
        {
            DriveWindow.BeforeStandalone(camera, ref input);
            Check(input.Ticket != 0 && input.Why == expected && input.Active == (expected == 0 ? 1 : 0),
                $"expected {expected} got {input.Why}, active={input.Active}, ticket={input.Ticket}.");
            return input;
        }
        static RustCameraDriveStats Finish(DriveWindow.WindowDrive step, int sent = 0) =>
            DriveWindow.AfterStandalone(step.Ticket, sent);

        try
        {
            var rejected = idle;
            rejected.ChaseWasIdle = 2;
            rejected.ChaseSuppressed = 1;
            int wasIdle = world.ChaseWasIdle, suppressed = world.ChaseSuppressed;
            bool invalid = false;
            try { DriveWindow.BeforeStandalone(camera, ref rejected); }
            catch (InvalidOperationException) { invalid = true; }
            Check(invalid && rejected.Ticket == 0 && world.ChaseWasIdle == wasIdle &&
                world.ChaseSuppressed == suppressed, "invalid input changed the camera.");
            Check(profile.Drive.Enforce("0"), "drive-off profile unavailable.");
            var stock = Begin(forward, 4);
            Check(stock.Forward == 1 && stock.Changed == 0 && Finish(stock).Held == 1,
                "disabled steering consumed the original forward key.");
            profile.Drive.Release();
            Check(profile.Drive.Enforce("1") && profile.Face.Enforce("0") &&
                profile.SideRun.Enforce("0") && profile.Turn.Enforce("0"), "profile refused.");
            var bad = forward;
            bad.Camera = camera.Value;
            bad.Rotation = DbCamera.RotOf(camera);
            bad.AiFlags = 65536;
            Check(DriveWindow.cxrs_drive_before(ref bad) == 0, "invalid AI flags accepted.");
            bad.AiFlags = 2;
            bad.Walk = -1;
            Check(DriveWindow.cxrs_drive_before(ref bad) == 0, "invalid walk accepted.");
            bad.Walk = 0;
            bad.Rotation.X = float.NaN;
            Check(DriveWindow.cxrs_drive_before(ref bad) == 0, "invalid rotation accepted.");

            var first = Begin(forward, 0);
            var held = first;
            Check(first.Changed == 1 && first.ChaseSuppressed == 1 && first.ChaseWasIdle == 0 &&
                first.Tenths is >= 0 and < 3600 && MathF.Abs(first.Facing.LengthSquared() - 1) < .001f &&
                first.Facing.Z == 0 && first.Forward == 1 && first.Walk == 0, "forward slot or direction.");
            Check(DriveWindow.cxrs_drive_before(ref held) == 0 &&
                DriveWindow.cxrs_drive_after(first.Ticket, 2) == 0 &&
                DriveWindow.cxrs_drive_after(0, 1) == 0, "accepted overlapping send or bad ticket.");
            byte foreign = 1;
            var other = new System.Threading.Thread(() => foreign = DriveWindow.cxrs_drive_after(first.Ticket, 1));
            other.Start();
            other.Join();
            Check(foreign == 0, "foreign receipt accepted.");
            var preview = Finish(first);
            Check(preview.Live == 1 && preview.ProbeOk == 1 && preview.Held == 1 &&
                preview.Sends == 0 && preview.Latches == 1 && DriveWindow.cxrs_drive_after(first.Ticket, 1) == 0,
                "preview counted as send or duplicate accepted.");
            var step = Begin(forward, 0);
            Check(Finish(step, 1).Sends == 1, "sender receipt missing.");
            var back = idle;
            back.Back = 1;
            var reverse = Begin(back, 0);
            Check(Vector3.Dot(first.Facing, reverse.Facing) < -.999f && reverse.Forward == 1 &&
                reverse.Back == 0 && Finish(reverse, 1).NoForward == 1, "back key.");
            var left = idle;
            left.StrafeLeft = 1;
            var right = idle;
            right.StrafeRight = 1;
            var west = Begin(left, 0);
            Finish(west);
            var east = Begin(right, 0);
            Check(Vector3.Dot(west.Facing, east.Facing) < -.999f &&
                MathF.Abs(Vector3.Dot(first.Facing, east.Facing)) < .001f, "strafe headings.");
            Finish(east);
            var walk = idle;
            walk.Walk = 1;
            walk.AiFlags = 65535;
            var slow = Begin(walk, 0);
            Check(slow.Walk == 1 && slow.Forward == 0, "walk became run.");
            Finish(slow);
            var cancel = forward;
            cancel.Back = 1;
            var opposed = Begin(cancel, 9);
            Check(opposed.Abort == 0 && Finish(opposed).Aborts == 0,
                "duplicated engine cancellation.");
            var denied = forward;
            denied.AiFlags = 0;
            Finish(Begin(denied, 8));
            denied = forward;
            denied.DriveEnabled = 0;
            Finish(Begin(denied, 8));
            denied = forward;
            denied.CreatureType = 9;
            Finish(Begin(denied, 7));

            // v0.18.6 aborts the mapped run when a gate closes even though
            // the physical turn key remains down.
            var turn = idle;
            turn.TurnLeft = 1;
            var mapped = Begin(turn, 0);
            Check(mapped.TurnLeft == 0 && mapped.Forward == 1, "turn key did not map to run.");
            Finish(mapped, 1);
            world.Dialog = 1;
            tick(CameraService.Gate.Dialog);
            var blocked = Begin(turn, 5);
            Check(blocked.Abort == 1 && Finish(blocked).Aborts == 1, "held gate did not abort.");
            var repeated = Begin(turn, 5);
            Check(repeated.Abort == 0 && Finish(repeated).Aborts == 1, "repeated held abort.");
            world.Dialog = 0;
            tick(CameraService.Gate.Active);

            profile.Face.Release();
            Check(profile.Face.Enforce("1"), "face mode unavailable.");
            var axis = Begin(turn, 12);
            Check(axis.TurnLeft == 0 && axis.Forward == 0 && axis.TurnAxis == 1 && Finish(axis).Held == 0,
                "turn-only input leaked translation.");
            var record = WindowFollow.StandaloneFollow(camera);
            float before = record.Yaw;
            world.ChaseSuppressed = 0;
            tick(CameraService.Gate.Active);
            Check(record.Yaw != before && world.ChaseSuppressed == 1, "turn axis did not reach camera.");
            turn.TurnLeft = 0;
            turn.TurnRight = 1;
            Check(Finish(Begin(turn, 12)).TurnAxis == -1, "right turn.");
            Check(Finish(Begin(idle, 1)).TurnAxis == 0, "turn axis survived release.");
            var interrupted = Finish(Begin(forward, 0), -1);
            Check(interrupted.Held == 0 && interrupted.NoForward == 0 && interrupted.Sends == 3, "interruption.");

            var pending = Begin(forward, 0);
            DriveWindow.StopStandalone(camera);
            Check(RustHost.CameraDriveStats().Live == 0 && DriveWindow.cxrs_drive_after(pending.Ticket, 1) == 0,
                "retired receipt.");
            DriveWindow.StartStandalone(camera);
            var fresh = Begin(forward, 0);
            Check(fresh.Ticket != pending.Ticket && DriveWindow.cxrs_drive_after(pending.Ticket, 1) == 0 &&
                Finish(fresh).Sends == 0, "stale receipt crossed binding.");
            // The camera's normal shutdown owns this outstanding step.
            Begin(forward, 0);
        }
        finally
        {
            profile.Turn.Release();
            profile.SideRun.Release();
            profile.Face.Release();
            profile.Drive.Release();
        }
        Console.WriteLine("CX camera drive keys=6 walk=1 turn=scene abort=held gated=dialog preview=unsent interrupted=cleared pending=retired thread=refused invalid=unchanged off=stock");
    }
}