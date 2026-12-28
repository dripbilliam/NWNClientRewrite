using System.Numerics;
using System.Text;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;
using CX.Framework;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The camera follows the actual player in the active TabTarget disclosure.
    // Only the root is needed. Never pose a second actor as this player.
    internal static unsafe void CheckTargetCamera(SeamRegistry registry, DbId camera, DbId scene,
        JsonElement actor, in TabTargetService.WindowArea area, int index, bool locked)
    {
        var player = area.Objects[0];
        var target = area.Objects[index];
        var position = actor.GetProperty("position");
        var direction = actor.GetProperty("orientation");
        string model = actor.GetProperty("model").GetString()!;
        if (area.Player != player.Id || area.Area != scene.Value ||
            actor.GetProperty("id").GetUInt32() != player.Id ||
            actor.GetProperty("nativeLifetime").GetInt64() != player.NativeLifetime ||
            actor.GetProperty("clientKnownLifetime").GetInt64() != player.KnownLifetime ||
            actor.GetProperty("kind").GetInt32() != player.Kind ||
            player.Pos != new Vector3(position.GetProperty("x").GetSingle(), position.GetProperty("y").GetSingle(),
                position.GetProperty("z").GetSingle()) || string.IsNullOrEmpty(model) ||
            TabTargetService.Lock != target.Id || RustHost.TabTargetStats().Aim != (locked ? 2 : 1) ||
            !DbCamera.BehaviorFollow(camera).IsNull || CameraService.Mode != -1)
            throw new InvalidDataException("Incorrect installed camera owner or target.");

        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        nint shell;
        fixed (byte* name = Encoding.ASCII.GetBytes(model + "\0")) shell = create((nint)name, 0, 0);
        var root = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(root)) throw new InvalidDataException("Missing installed camera subject " + model);
        Vector3 start = DbCamera.PosOf(camera);
        Quaternion rotation = DbCamera.RotOf(camera);
        float fov = DbCamera.ViewAngleOf(camera);
        nint world = SceneDb.SceneFacade[scene.Index];
        try
        {
            ((delegate* unmanaged<nint, int, void>)GobSlot(shell, 34))(shell, EngineLayout.GobKindCreature);
            ((delegate* unmanaged<nint, void>)GobSlot(shell, 67))(shell);
            ObjectSlots.JoinScene(root, shell, scene, world);
            PoseRoot(root, player.Pos, Quaternion.Identity);
            WindowFollow.BindStandalone(camera, root);
            try { CameraWindow.StartStandalone(camera); }
            catch { WindowFollow.ReleaseStandalone(camera); throw; }
            nint address;
            CameraWindow.Inputs retired;
            try
            {
                DriveWindow.StartStandalone(camera);
                ref var input = ref CameraWindow.StandaloneInputs(camera);
                input.Controlled = input.Attached = player.Id;
                input.Mode = 1;
                input.CreatureType = player.Kind;
                input.Position = player.Pos;
                input.Orientation = new(direction[0].GetSingle(), direction[1].GetSingle(), direction[2].GetSingle());
                input.Animation = actor.GetProperty("animation").GetInt32();
                input.Combat = player.Combat;
                var follow = WindowFollow.StandaloneFollow(camera);
                address = follow.Ptr;
                if (new CAurBehavior(follow.Ptr).Target.Ptr != shell || SceneDb.ObjPos[root.Index] != player.Pos)
                    throw new InvalidDataException("CX followed another subject.");
                follow.Focus = player.Pos;
                follow.Yaw = 16;
                follow.Pitch = 58;
                follow.Dist = 5;
                int steps = 0;
                bool turned = false, tilted = false;
                while (steps < 180)
                {
                    AnimateScene(world, .016f);
                    CameraWindow.StandaloneInputs(camera);
                    var report = RustHost.CameraReport();
                    if (CameraWindow.StandaloneSolves != ++steps || report.Gate != (byte)CameraService.Gate.Active ||
                        report.Mode != 1 || report.Live == 0 || report.ProbeOk == 0 ||
                        TabTargetService.Lock != target.Id || !float.IsFinite(DbCamera.PosOf(camera).LengthSquared()))
                        throw new InvalidDataException($"CX target camera gate={report.Gate} mode={report.Mode} steps={steps}.");
                    turned |= report.RecenterVel != 0;
                    tilted |= follow.Pitch != 58;
                    if (turned && report.RecenterVel == 0 && (locked || RustHost.TabTargetStats().Aim == 0)) break;
                }
                if (!turned || !tilted || steps >= 180 || follow.Yaw == 16 || input.ChaseSuppressed == 0 ||
                    DbCamera.PosOf(camera) == start || RustHost.TabTargetStats().Aim != (locked ? 2 : 0))
                    throw new InvalidDataException($"CX target camera did not settle. Yaw={follow.Yaw} pitch={follow.Pitch} steps={steps} aim={RustHost.TabTargetStats().Aim} chase={input.ChaseSuppressed}.");
                CheckTargetDrive(camera, player.AiFlags, target.Id, locked);
                retired = input;
            }
            finally { CameraWindow.ReleaseFollow(camera); }
            // A withdrawn player can remain in the scene as an ordinary actor.
            if (!SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != scene ||
                CameraWindow.cxrs_camera_window_edge(address, ref retired, .016f, 1) != 0 ||
                CameraWindow.StandaloneSolves != 0 || !SceneDb.CamFollow[camera.Index].IsNull ||
                !DbCamera.BehaviorFollow(camera).IsNull || TabTargetService.Lock != target.Id)
                throw new InvalidDataException("A withdrawn camera followed the still-admitted player.");
        }
        finally
        {
            ObjectSlots.DestroyRecord(root);
            DbCamera.SetPosition(camera, start);
            DbCamera.SetOrientation(camera, rotation);
            DbCamera.SetViewAngle(camera, fov);
        }
        if (SceneDb.Objects.Valid(root) || !DbCamera.BehaviorFollow(camera).IsNull ||
            CameraService.Mode != -1 || RustHost.CameraReport().Live != 0 || RustHost.CameraDriveStats().Live != 0 ||
            TabTargetService.Lock != target.Id || TabTargetService.LockedOn != locked)
            throw new InvalidDataException("Camera release retained an actor or changed the target.");
        Console.WriteLine($"CX target camera model={model} player={player.Id} target={target.Id} mode={(locked ? "locked" : "once")} yaw=turned pitch=tilted chase=suppressed stale=refused release=clean");
    }
}
