using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Anim;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private int _footRays, _footTileHits;
    private float _rampSpread;

    // Inspect the live DbAnim result after the frame that submitted its grafts.
    private unsafe void CheckFootInputs(VkBackend vk, ExtenderLog log, uint id, string stage,
                                        float delta, Vector3 point)
    {
        void Require(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException($"Foot inputs 23A {stage} failed. {detail}");
        }
        var source = (IStandalonePoseSource)this;
#if NWNANALOG_STANDALONE
        static bool Current(DbId id) => PoseInputs.Live(id);
#else
        static bool Current(DbId id) => !id.IsNull && PoseService.StandaloneObject((nint)id.Value) == id;
#endif
#if NWNANALOG_STANDALONE
        Require(PoseRig.Db && RustHost.AnimPoseArmed() && DbAnim.PoseBefore != null && DbAnim.PoseAfter != null &&
                AnimKnobs.FootIk.V && RustHost.AnimSceneRayArmed() && DbScene.World() == Scene &&
                RustHost.AnimSceneRayWorldScene() == RequireSceneFacade(),
#else
        Require(PoseService.Standalone && PoseRig.Db && RustHost.AnimPoseArmed() &&
                DbAnim.PoseWearer != null && DbAnim.PoseBefore != null && DbAnim.PoseAfter != null && AnimKnobs.FootIk.V &&
                SceneRay.Armed && SceneRay.WorldScene() == (nint)Scene.Value && DbScene.World() == Scene && RequireSceneFacade() != 0,
#endif
            "standalone DB pose or scene ray inactive");
        if (stage == "feet-removed")
        {
            Require(ActorCount == 0 && ActorParts == 0 && PoseOwners == 0 && source.Player.IsNull &&
                _poseHandles.Length > 0 && _poseHandles.All(o => !SceneDb.Objects.Valid(o) &&
                !source.TryActor(o, out _) && !Current(o)), "retained parts");
            return;
        }
        Require(stage is "feet-ramp" or "feet-turn" or "feet-turned" or "feet-stairs" or "feet-settle", "unknown stage");
        var actor = BodyOf(id);
        var root = actor.Root;
        if (stage == "feet-ramp")
        {
            _poseHandles = actor.Pieces.ToArray();
            SetLighting(0, false, true, new(.85f), new(.85f), new(.5f, -.45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 60, 85, .25f, 100);
            PresentTarget.Ensure(640, 360);
        }
        Require(actor.Posed && actor.Pieces.SequenceEqual(_poseHandles) && ActorCount == 1 &&
            source.Player == root && PoseOwners == _poseHandles.Length &&
            _poseHandles.All(o => SceneDb.ObjFacade[o.Index] != 0 && CX.Alloy.Seam.Facade.ObjectId(SceneDb.ObjFacade[o.Index]) == o && source.TryActor(o, out var a) &&
                a.Owner == root && Current(o)), "changed owner or facade");
        for (int i = 0; !TexRegistry.TexturesReady(); ++i)
        {
            if (i >= 1800) throw new TimeoutException("Foot check textures did not become resident.");
            Thread.Sleep(1);
        }
        PreparePresentation(id, delta);
        SceneDb.SceneFocus[Scene.Index] = point;
        bool stairs = stage == "feet-stairs";
        var ray = Vector3.Normalize(stairs ? new Vector3(.65f, -.66f, .65f) : new Vector3(.35f, 1, .48f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -ray, Vector3.UnitZ));
        if (stairs) AlloyRenderer.CameraCut();
        var eye = point + new Vector3(0, 0, .90f) + ray * 3.4f;
        var pixels = TilePixelCheck.ReadFrame(this, vk, eye, camera, 42, delta);
        if (stairs)
        {
            File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
                "host-data", "feet-stairs-entry.bgra"), pixels);
            for (int i = 0; i < 5; ++i)
                pixels = TilePixelCheck.ReadFrame(this, vk, eye, camera, 42, 0f);
        }
        Require(vk.Faults == 0 && vk.Presents == 0 &&
            Vector3.Distance(point, SceneDb.ObjWorld[root.Index].Translation) < .0001f, "rendered root");
        if (stage == "feet-settle") return;
        if (stage == "feet-turned") Require(DbAnim.CurrentAnimation(root) == "pause1", "idle did not resume");
        int visible = 0;
        for (int y = 42; y < 228; ++y)
        for (int x = 260; x < 364; ++x)
        {
            int i = (y * 640 + x) * 4;
            int b = pixels[i], g = pixels[i + 1], r = pixels[i + 2];
            if (r > 160 && g > 90 && r > g + 17 && g > b + 12) ++visible;
        }
        log.Info($"Foot inputs 23A {stage} visible={visible}");
        Require(visible > 400, "character not visible over the floor");
        File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
            "host-data", stage + ".bgra"), pixels);

        PoseService.Bones bones = default;
        PoseRig.FindBones(root, RigMap.Stock, ref bones);
        Require(bones.Legs, "incomplete installed leg chain");
        Vector3 Joint(nint handle)
        {
            int p = PoseRig.Index(handle);
            Require(SceneDb.Parts.LiveAt(p) && SceneDb.PartObj[p] == root, "absent leg joint");
            DbAnim.PoseWorld(p, out Vector3 solved, out _);
            Require(Vector3.Distance(solved, SceneDb.PartWorld[p].Translation) < .0002f, "stale joint");
            return solved;
        }
        var right = Joint(bones.RFoot);
        var left = Joint(bones.LFoot);
#if NWNANALOG_STANDALONE
        var contacts = RustHost.TakePoseCheck();
        int rays = _footRays + contacts.Rays, hits = _footTileHits + contacts.Tiles;
        int placeable = contacts.Placeables;
        bool rayArmed = RustHost.AnimSceneRayArmed();
#else
        int rays = FootPlacement.Rays, hits = FootPlacement.Tile, placeable = FootPlacement.Placeable;
        bool rayArmed = SceneRay.Armed;
#endif
        log.Info($"Foot inputs 23A {stage} armed={RustHost.AnimPoseArmed()} before={DbAnim.PoseBefore != null} after={DbAnim.PoseAfter != null} ray={rayArmed} rays={rays} sceneShell={SceneDb.SceneFacade[Scene.Index] != 0} actorShell={SceneDb.ObjFacade[root.Index] != 0} R={right} L={left} tile={hits} placeable={placeable}");
        Require(rays >= _footRays + 2 && hits >= _footTileHits + 2 && hits <= rays &&
            placeable == 0, "missing CX tile contacts during animation");
        _footRays = rays;
        _footTileHits = hits;

        // Independent observations through the registered scene. The counters above
        // belong to CX's actual foot probes, and must not include these checks.
        float Height(Vector3 at)
        {
            var high = new Vector3(at.X, at.Y, point.Z + AnimKnobs.Max.V);
            var low = new Vector3(at.X, at.Y, point.Z - AnimKnobs.Max.V);
#if NWNANALOG_STANDALONE
            if (!SceneRay.DbCast(RequireSceneFacade(), high, low, CX.Alloy.Seam.Facade.ObjectShell(root),
                    out var hit, out var shell, statics: true))
                return float.NaN;
            // CX returns no shell for static ground. The fixture has no placeables.
            var support = shell == 0 ? default : CX.Alloy.Seam.Facade.ObjectId(shell);
            Require(shell == 0 || (SceneDb.Objects.Valid(support) && (SceneDb.ObjFlags[support.Index] & ObjFlag.Tile) != 0),
                $"Unexpected support below {at}");
#else
            if (!SceneRay.Cast((nint)Scene.Value, high, low, (nint)root.Value, out var hit, out var obj, statics: true))
                return float.NaN;
            Require(SceneRay.IsTile(obj) && !SceneRay.IsPlaceable(obj), $"wrong support {obj} below {at}");
#endif
            return hit.Z;
        }
        var axis = stairs ? Vector3.UnitY * .30f : Vector3.UnitX * .10f;
        var low = Height(point - axis);
        var mid = Height(point);
        var high = Height(point + axis);
        float rightFloor = Height(right), leftFloor = Height(left);
        float floor = rightFloor - leftFloor, spread = right.Z - left.Z;
        float error = MathF.Abs(spread - floor);
        log.Info($"Foot inputs 23A {stage} surface={low},{mid},{high} under={rightFloor},{leftFloor} ankleSpread={spread} floorSpread={floor} error={error}");
        Vector3 expected = stairs ? new(.20f, .40f, .60f) : new(.5702f, .6127f, .6551f);
        Require(Vector3.Distance(new(low, mid, high), expected) < .003f, "wrong installed surface");
        Require(float.IsNaN(Height(new(-10, -10, 0))), "hit outside both tiles");
#if NWNANALOG_STANDALONE
        Require(RustHost.TakePoseCheck() is { Rays: 0, Tiles: 0, Placeables: 0 },
            "inspection changed CX probe counts");
#else
        Require(FootPlacement.Rays == rays && FootPlacement.Tile == hits, "inspection changed CX probe counts");
#endif
        Require(error <= (stage == "feet-turn" ? .09f : .035f) &&
            right.Z - rightFloor is > .09f and < .23f && left.Z - leftFloor is > .09f and < .23f,
            $"ankles did not follow floor, spread={spread} floor={floor} error={error}");
        if (stage == "feet-ramp") _rampSpread = spread;
        if (stage == "feet-turned") Require(_rampSpread > .1f && floor < -.035f && spread < 0f, "turn did not swap raised foot");
        if (stairs) Require(spread < -.18f, "missing step height");

        int FootDraws(string name, nint handle)
        {
            int ankle = PoseRig.Index(handle);
            var piece = actor.Pieces.Single(o => SceneDb.ObjModel[o.Index]?.Name == name);
            int i = piece.Index;
            Require(DbAnim.Grafted(i) && SceneDb.ObjAttachTo[i] == root && SceneDb.ObjAttachPart[i] == ankle &&
                NearPose(SceneDb.ObjWorld[i], SceneDb.PartWorld[ankle]), $"detached {name} from corrected joint {ankle}");
            int draws = 0, first = SceneDb.ObjPartFirst[i];
            for (int p = first; p < first + SceneDb.ObjPartCount[i]; ++p)
            {
                int slot = SceneDb.PartSlot[p];
                if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                int draw = Array.IndexOf(AlloyRenderer._dSlot, slot, 0, AlloyRenderer._drawN);
                if (draw < 0 || AlloyRenderer._dCount[draw] <= 0) continue;
                Require(NearPose(AlloyRenderer._dData[slot].Model, SceneDb.PartWorld[p]), $"stale foot draw {name}/{p}");
                ++draws;
            }
            Require(draws > 0, $"missing submitted foot {name}");
            return draws;
        }
        int drawnR = FootDraws("pmh0_footr001", bones.RFoot);
        int drawnL = FootDraws("pmh0_footl001", bones.LFoot);
        log.Info($"Foot inputs 23A {stage} submitted feet right={drawnR} left={drawnL}");
    }
}
