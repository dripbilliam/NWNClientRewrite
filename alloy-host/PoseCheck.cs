using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Seam;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckPose(long id, byte* stage, double delta, double x, double y, double z,
                                double dx, double dy, double scale)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area)
                throw new InvalidOperationException("Expected an offscreen actor pose check.");
            area.CheckPose(_vk!, _log!, checked((uint)id), Text(stage), (float)delta,
                new((float)x, (float)y, (float)z), new((float)dx, (float)dy, 0), (float)scale);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Save just the handles and matrices, never references to models or GPU resources.
    private DbId[] _poseHandles = [];
    private int _teleportCloth;
    private float _turnedCenter;
    private long _lastPoseMoves;
    private readonly Dictionary<int, Matrix4x4> _poseRecords = new();

    internal void CheckPose(VkBackend vk, ExtenderLog log, uint id, string stage, float delta,
                            Vector3 point, Vector3 facing, float scale)
    {
        if (stage.StartsWith("feet-", StringComparison.Ordinal))
        {
            CheckFootInputs(vk, log, id, stage, delta, point);
            return;
        }
        void Require(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException($"Pose 22 {stage} failed. {detail}");
        }
        bool transfer = stage is "transferred" or "targeted", removed = stage == "removed";
        Require(stage is "initial" or "stationary" or "turning" or "turned" or "correction" or "corrected" or
            "teleport" or "scaled" or "recycled" or "stale" or "moved" || transfer || removed, "stage");
        Require(ActorCount == (removed ? 0 : transfer ? 2 : 1), "actor count");
        if (stage == "initial")
        {
            SetLighting(0, false, true, new(.9f), new(.9f), new(.5f, -.45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 60, 85, .25f, 100);
            PresentTarget.Ensure(640, 360);
        }
        if (stage == "recycled" || removed)
        {
            Require(_poseHandles.Length == (removed ? 30 : 15) && _poseHandles.All(o => !SceneDb.Objects.Valid(o)),
                "old model lifetime survived");
            Require(SceneDb.CamFollow[Camera.Index].IsNull, "old camera owner survived");
            _poseRecords.Clear();
        }
        else Require(_poseHandles.All(SceneDb.Objects.Valid), "unexpected body replacement");
        _poseHandles = _actors.Values.SelectMany(b => b.Pieces).ToArray();
        // As in LiveClient.Draw, wait for residency before preparing presentation.
        for (int i = 0; !TexRegistry.TexturesReady(); ++i)
        {
            if (i >= 1800) throw new TimeoutException("Pose textures did not become resident.");
            Thread.Sleep(1);
        }
        bool windCheck = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_GUST_CHECK") == "1";
        if (windCheck && stage == "initial")
        {
            var root = _actors[id].Root;
            SetCreatureWind(root, true);
            Require((SceneDb.ObjSeamFlags[root.Index] & (uint)SeamFlag.Wind) != 0 &&
                    SceneDb.ObjSeamWind[root.Index] == 2.5f, "CX rejected the wind setting");
        }
        PreparePresentation(id, delta);
        SceneDb.SceneFocus[Scene.Index] = point;
        // Fixed camera. Capture the first frame including the jump, with no history reset.
        var target = new Vector3(10, 5, 1);
        var ray = Vector3.Normalize(new Vector3(0, -1, .76f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -ray, Vector3.UnitZ));
        var pixels = TilePixelCheck.ReadFrame(this, vk, target + ray * 11.5f, camera, 40, delta);
        if (windCheck && stage is "stationary" or "correction")
        {
            Span<Vector3> positions = stackalloc Vector3[4];
            Span<float> radius = stackalloc float[4], life = stackalloc float[4],
                strength = stackalloc float[4], remaining = stackalloc float[4];
            int count = AlloyWind.PointSources(positions, radius, life, strength, remaining);
            Require(stage == "stationary" ? count == 0 :
                count == 1 && Vector3.Distance(positions[0], point) < .001f && radius[0] == 1f &&
                MathF.Abs(life[0] - .25f) < .001f && strength[0] == 2.5f,
                $"SetWind accepted, {count} sources at {point}, CX wind {AlloyWind.Describe()}");
        }
        void Save(string name, byte[] image) => File.WriteAllBytes(Path.Combine(
            Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!, "host-data", $"pose-{name}.bgra"), image);
        Save(stage, pixels);
        var left = PoseCloth(pixels, 0);
        var right = PoseCloth(pixels, 320);
        log.Info($"Pose 22 {stage} cloth left={left} right={right} moves={ActorMoves}");
        Require(vk.Presents == 0 && vk.Faults == 0, "Vulkan frame");
        if (removed)
        {
            Require(ActorParts == 0 && SceneDb.CamFollow[Camera.Index].IsNull, "parts or camera still attached");
            Require(left.Count + right.Count < 60, "visible withdrawn body");
            for (int i = 1; i < 32; ++i)
                pixels = TilePixelCheck.ReadFrame(this, vk, target + ray * 11.5f, camera, 40);
            Save("settled", pixels);
            int residue = PoseCloth(pixels, 0).Count + PoseCloth(pixels, 320).Count;
            Require(residue < 10 && vk.Faults == 0, "persistent trace after removal");
            log.Info($"Pose 22 removed all models and camera owners. Cloth after 32 frames={residue}");
            return;
        }
        if (stage is "stationary" or "stale" or "transferred")
            Require(_lastPoseMoves == ActorMoves, "unmodified actor was recomposed");
        _lastPoseMoves = ActorMoves;
        Require(SceneDb.CamFollow[Camera.Index] == BodyOf(id).Root, "camera followed the wrong actor");
        if (!transfer) Require((point.X < 10 ? right : left).Count < 60, "duplicate or stale actor");
        if (stage == "turned") _turnedCenter = left.Center;
        if (stage == "correction") Require(left.Center - _turnedCenter is > 6 and < 16, "correction snapped or stalled");
        if (stage == "corrected") Require(left.Center - _turnedCenter is > 36 and < 50, "correction endpoint");
        if (stage == "teleport") _teleportCloth = right.Count;
        if (stage == "scaled") Require(_teleportCloth > 0 && right.Count > 1.25f * _teleportCloth, "robe did not grow");
        foreach (var (key, body) in _actors)
        {
            bool former = key != id;
            Require(!former || transfer, "wrong owner");
            var origin = former ? new Vector3(7, 5, 0) : point;
            var heading = former ? -Vector3.UnitX : facing;
            float factor = former ? 1 : scale;
            // Use the fixed view's horizontal projection to check the actual red garment.
            var cloth = origin.X < 10 ? left : right;
            float depth = 11.5f - Vector3.Dot(origin + Vector3.UnitZ * factor - target, ray);
            float center = 320 + (origin.X - 10) * 180 / (depth * MathF.Tan(20 * MathF.PI / 180));
            Require(cloth.Count > 175 && Math.Abs(center - cloth.Center) < 12, $"wrong robe location {key}");
            ref readonly var root = ref SceneDb.ObjWorld[body.Root.Index];
            float distance = Vector3.Distance(root.Translation, origin);
            float forward = Vector3.Distance(Vector3.TransformNormal(Vector3.UnitY, root), heading * factor);
            Require(distance < .0001f && forward < .0001f &&
                Vector3.Distance(Vector3.TransformNormal(Vector3.UnitZ, root), Vector3.UnitZ * factor) < .0001f,
                $"unexpected root {key} at {root.Translation} heading error {forward}");
            int hand = DbAnim.PartByName(body.Root, "rhand");
            Require(hand >= 0, "missing hand");
            int robe = 0, blades = 0, records = 0, history = 0;
            foreach (var obj in body.Pieces)
            {
                int o = obj.Index;
                string name = SceneDb.ObjModel[o]!.Name;
                bool sword = name.StartsWith("wswls_", StringComparison.Ordinal);
                if (sword) Require(SceneDb.ObjAttachTo[o] == body.Root && SceneDb.ObjAttachPart[o] == hand &&
                    Vector3.Distance(SceneDb.ObjWorld[o].Translation, SceneDb.PartWorld[hand].Translation) < .001f,
                    $"detached {name}");
                bool seen = false;
                int first = SceneDb.ObjPartFirst[o];
                for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
                {
                    int slot = SceneDb.PartSlot[p];
                    if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                    int draw = Array.IndexOf(AlloyRenderer._dSlot, slot, 0, AlloyRenderer._drawN);
                    if (draw < 0 || AlloyRenderer._dCount[draw] <= 0) continue;
                    ref readonly var rec = ref AlloyRenderer._dData[slot];
                    Require(NearPose(rec.Model, SceneDb.PartWorld[p]), $"stale draw {name}/{p}");
                    if (_poseRecords.TryGetValue(p, out var last)) ++history;
                    else last = rec.Model;
                    Require(NearPose(rec.Prev, last), $"previous draw {name}/{p} {rec.Prev.Translation} expected {last.Translation}");
                    _poseRecords[p] = rec.Model;
                    ++records;
                    seen = true;
                }
                if (seen && sword) ++blades;
                if (seen && name == "pme0_robe005") ++robe;
            }
            log.Info($"Pose 22 {stage} owner={key} position={origin} scale={factor} distance={distance} forwardError={forward} draws={records} history={history} robe={robe} sword={blades}");
            Require(robe == 1 && blades == 3, "missing robe or weapon");
            Require(history == (stage is "initial" or "recycled" || stage == "transferred" && !former ? 0 : records), "draw lifetime");
        }
    }

    private static (int Count, float Center) PoseCloth(byte[] image, int start)
    {
        int sum = 0, n = 0;
        for (int y = 0; y < 360; ++y)
        for (int x = start; x < start + 320; ++x)
        {
            int i = (640 * y + x) * 4;
            int r = image[i+2], g = image[i+1], b = image[i];
            if (r <= 1.65f*g + 4 || r <= 1.35f*b + 4) continue;
            sum += x;
            ++n;
        }
        return (n, n > 0 ? (float)sum/n : 0);
    }

    private static bool NearPose(in Matrix4x4 a, in Matrix4x4 b) =>
        Vector3.Distance(a.Translation, b.Translation) < .0002f &&
        Vector3.Distance(Vector3.TransformNormal(Vector3.UnitX, a), Vector3.TransformNormal(Vector3.UnitX, b)) < .0002f &&
        Vector3.Distance(Vector3.TransformNormal(Vector3.UnitY, a), Vector3.TransformNormal(Vector3.UnitY, b)) < .0002f &&
        Vector3.Distance(Vector3.TransformNormal(Vector3.UnitZ, a), Vector3.TransformNormal(Vector3.UnitZ, b)) < .0002f;
}
