using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Anim;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckPlaybackAt(long id, byte* stage, double delta, double x, double y, double z)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area)
                throw new InvalidOperationException("Expected an offscreen playback check.");
            area.CheckPlayback(_vk!, _log!, checked((uint)id), Text(stage), (float)delta, new((float)x, (float)y, (float)z));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal object? PlaybackSample { get; private set; }
    private DbId[] _playbackHandles = [];
    private int _playbackFrame;
    private string _lastPhase = "";
    private int _phaseFrame;
    private int _fullWeightSamples;
    private float _maxSamplingError;
    private float _runPhase;
    private int _runBladePixels;
    private bool _procedural;
    private string CapturePrefix => _procedural ? "playback-active" : "playback";

    // Isolate interpolation and crossfade from CX's additional motion in
    // the authored-clip control. These knobs are local to that test process.
    private static void IsolateAuthoredClips()
    {
        foreach (string key in new[] { "footik", "stride", "footsteps", "syncattach", "lookbody",
                                       "diagonal", "pivot", "blend", "mass", "follow", "aim" })
            ((Knob<bool>)KnobGroup.Find("anim." + key)!).V = false;
        foreach (string key in new[] { "lean", "hitreact" })
            ((Knob<float>)KnobGroup.Find("anim." + key)!).V = 0f;
    }

    // CX applies the wearer's corrected local rotations after both clip
    // evaluations. This also checks a fade when raw run weights can differ.
    private static int CheckGarmentPose(DbId root, DbId robe, int frame)
    {
        PoseService.Bones body = default, cloth = default;
        PoseRig.FindBones(root, RigMap.Stock, ref body);
        PoseRig.FindBones(robe, RigMap.Stock, ref cloth);
        int matched = 0;
        for (int k = 0; k < PoseService.Bones.Count; ++k)
        {
            if (body[k] == 0 || cloth[k] == 0) continue;
            Quaternion a = SceneDb.PartRot[PoseRig.Index(body[k])];
            Quaternion b = SceneDb.PartRot[PoseRig.Index(cloth[k])];
            float error = Math.Abs(1f - Math.Abs(Quaternion.Dot(Quaternion.Normalize(a), Quaternion.Normalize(b))));
            if (!(error < .000002f))
                throw new InvalidDataException($"Robe differs from wearer at frame {frame}, joint {k}, rotation error {error}.");
            ++matched;
        }
        if (matched != 10) throw new InvalidDataException($"Expected 10 matching joints, found {matched} in the equipped robe.");
        return matched;
    }

    // Observations only. Re-read the slots after every advance, since removing a
    // completed run can move the remaining runs within the pool.
    private static object[] ObserveRuns(DbId obj)
    {
        var runs = new object[DbAnim.RunCount(obj)];
        for (int i = 0; i < runs.Length; ++i)
        {
            int slot = DbAnim.RunSlot(obj, i);
            runs[i] = new
            {
                clip = DbAnim.RunAnim(slot)?.Name, rate = DbAnim.RunRate(slot),
                time = DbAnim.RunTime(slot), blend = DbAnim.RunBlend(slot),
                fade = DbAnim.RunFade(slot), flags = DbAnim.RunFlagsOf(slot),
                scale = DbAnim.RunPosScale(slot)
            };
        }
        return runs;
    }

    internal void CheckPlayback(VkBackend vk, ExtenderLog log, uint id, string stage, float delta, Vector3 origin)
    {
        void Require(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException($"Playback 23 {stage} at {_playbackFrame} failed. {detail}");
        }
        if (stage is "removed" or "late_removed")
        {
            Require(_playbackHandles.Length == 15 && _playbackHandles.All(o => !SceneDb.Objects.Valid(o)) &&
                ActorCount == 0 && ActorParts == 0 && vk.Faults == 0, "retained models or Vulkan faults");
            PlaybackSample = null;
            Require(_playbackFrame == 207 && _fullWeightSamples > 100, "incomplete camera or pose samples");
            if (_procedural) Require(_maxSamplingError > .005f, "expected CX to modify the raw pose");
            log.Info($"Playback 23 retired after {_playbackFrame} frames, {_fullWeightSamples} full-weight samples, largest offset from authored wrist {_maxSamplingError}");
            return;
        }
        if (_playbackFrame == 0)
        {
            // The control runs in its own offscreen process. Exercise the public
            // procedural animation setting without queuing any config write.
            bool stock = stage == "stock";
            _ = CX.Services.Anim.AnimKnobs.Curves.V;
            var motion = KnobGroup.Find("anim.enabled") as Knob<bool> ??
                throw new InvalidOperationException("Animation setting unavailable.");
            if (stock)
            {
                motion.V = false;
                stage = "initial";
            }
            else if (stage == "procedural")
            {
                _procedural = true;
                stage = "initial";
                Require(RustHost.AnimPoseArmed() && CX.Services.Anim.AnimKnobs.Stride.V &&
                    CX.Services.Anim.AnimKnobs.SyncAttach.V && CX.Services.Anim.AnimKnobs.FootIk.V,
                    "inactive CX pose service");
            }
            else IsolateAuthoredClips();
            bool curves = CX.Services.Anim.AnimKnobs.Curves.V;
            float weight = CX.Services.Anim.CrossfadeService.Weight(.25f);
            log.Info($"Playback 23 stock={stock} curves={curves} quarterBlend={weight}");
            Require(curves == !stock && weight == (stock ? .25f : .15625f), "animation settings");
        }
        Require(stage is "hidden" or "late" or "continued" or "initial" or "walk" or "reverse" or "interrupt" or "run" or "strike" or "recover", "unknown stage");
        if (stage == "initial")
        {
            SetLighting(0, false, true, new(.85f), new(.85f), new(.5f, .45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 60, 85, .25f, 100);
            PresentTarget.Ensure(640, 360);
        }
        _phaseFrame = _lastPhase == stage ? _phaseFrame + 1 : 1;
        _lastPhase = stage;
        ++_playbackFrame;
        for (int i = 0; !TexRegistry.TexturesReady(); ++i)
        {
            if (i >= 1800) throw new TimeoutException("Playback textures did not become resident.");
            Thread.Sleep(1);
        }
        PreparePresentation(stage == "hidden" ? 0 : id, delta);
        var focus = origin + new Vector3(0, 0, .9f);
        SceneDb.SceneFocus[Scene.Index] = origin;
        var ray = Vector3.Normalize(new Vector3(.6f, 1, .25f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -ray, Vector3.UnitZ));
        var pixels = TilePixelCheck.ReadFrame(this, vk, focus + ray * 3.6f, camera, 40, delta);
        Require(vk.Faults == 0 && vk.Presents == 0, "offscreen draw");
        if (stage == "hidden")
        {
            Require(ActorCount == 0 && ActorParts == 0 && _playbackHandles.Length == 15 &&
                _playbackHandles.All(o => !SceneDb.Objects.Valid(o)), "undisclosed actor retained");
            PlaybackSample = null;
            if (_phaseFrame == 11)
            {
                int cloth = CreaturePixels(pixels).Cloth;
                log.Info($"Playback 23 hidden/11 cloth={cloth}");
                Require(cloth < 500, "withdrawn robe still visible");
                File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
                    "host-data", $"{CapturePrefix}-hidden-11.bgra"), pixels);
            }
            return;
        }
        var body = BodyOf(id);
        Require(body.Posed && body.Pieces.Count == 15 && ActorCount == 1, "installed wizard");
        if (stage is "initial" or "late") _playbackHandles = body.Pieces.ToArray();
        Require(body.Pieces.SequenceEqual(_playbackHandles), "replaced actor");
        var root = body.Root;
        DbId robe = body.Pieces[11];
        if (_procedural)
        {
            int matched = CheckGarmentPose(root, robe, _playbackFrame);
            if (stage == "initial") log.Info($"Playback 23A compared {matched} corresponding robe joints per frame");
        }
        Require(Vector3.Distance(origin, SceneDb.ObjWorld[root.Index].Translation) < .0001f, "incorrect moving root");
        if (_playbackFrame == 141)
        {
            Require(EnvProbe.Ready && EnvProbe.Captures == 1, "missing environment reflection at reveal");
            log.Info($"Playback 23 {stage} probe={EnvProbe.Origin} captures={EnvProbe.Captures}");
        }
        int hand = DbAnim.PartByName(root, "rhand");
        Require(hand >= 0 && SceneDb.ObjModel[robe.Index]?.Name == "pme0_robe005", "wrist or robe");
        var wrist = SceneDb.PartWorld[hand].Translation;
        var local = wrist - origin;
        Require(DbAnim.RunCount(root) > 0, "empty body");
        int current = DbAnim.RunSlot(root, 0);
        var animation = DbAnim.RunAnim(current)!;
        if (DbAnim.RunBlend(current) == 1f && animation.Name is "walk" or "run" or "1hslasho")
        {
            DbAnim.PoseWorld(hand, out var solved, out _);
            Require(Vector3.Distance(wrist, solved) < .0002f, "stale corrected arm");
            var reference = DbAnim.SampledPos(hand, animation, DbAnim.RunTime(current), DbAnim.RunPosScale(current));
            float error = Vector3.Distance(wrist, Vector3.Transform(reference, SceneDb.ObjWorld[root.Index]));
            if (_procedural) Require(float.IsFinite(error), "invalid corrected wrist");
            else Require(error < .001f, $"CX wrist differs from its keyed arm by {error} in {animation.Name}");
            _maxSamplingError = Math.Max(_maxSamplingError, error);
            ++_fullWeightSamples;
        }
        if ((_phaseFrame == 30 && stage is "run" or "strike") || (_phaseFrame == 18 && stage == "continued"))
        {
            DbAnim.GetAnimation(root, "run", out var phase, out float length);
            Require(length > 0 && phase > 0, "lost running base");
            // At the same gait phase, the slash extends the blade across
            // the right side of the view. During the run it is upright.
            int side = BladePixels(pixels, 395, 172, 512, 226);
            int upright = BladePixels(pixels, 312, 30, 367, 150);
            log.Info($"Playback 23 blade {stage} phase={phase} upright={upright} side={side}");
            if (stage == "run")
            {
                Require(upright > 400 && side < 60, "missing upright blade");
                _runPhase = phase;
                _runBladePixels = side;
            }
            else Require(Math.Abs(phase - _runPhase) < (_procedural ? .02f : .0001f) && upright < 100 &&
                side > _runBladePixels + 200, "no visible strike at matched phase");
        }
        int weapons = 0, skins = 0;
        for (int index = 11; index < body.Pieces.Count; ++index)
        {
            int o = body.Pieces[index].Index;
            bool sword = index > 11;
            if (sword) Require(SceneDb.ObjAttachPart[o] == hand && SceneDb.ObjAttachTo[o] == root &&
                Vector3.Distance(SceneDb.ObjWorld[o].Translation, wrist) < .001f, "detached blade");
            int first = SceneDb.ObjPartFirst[o];
            bool submitted = false;
            for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
            {
                int slot = SceneDb.PartSlot[p];
                if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                int draw = Array.IndexOf(AlloyRenderer._dSlot, slot, 0, AlloyRenderer._drawN);
                if (draw < 0 || AlloyRenderer._dCount[draw] <= 0) continue;
                ref readonly var rec = ref AlloyRenderer._dData[slot];
                Require(NearPose(rec.Model, SceneDb.PartWorld[p]), "outdated weapon or cloth matrix");
                submitted = true;
                if (!sword && AlloyRenderer.SlotSkinned(slot) && SceneDb.PartBoneBase[p] >= 0) ++skins;
            }
            if (sword && submitted) ++weapons;
        }
        Require(weapons == 3 && skins == 1, $"sword={weapons}, skins={skins}");
        PlaybackSample = new
        {
            frame = _playbackFrame, tick = _phaseFrame, body = ObserveRuns(root), robe = ObserveRuns(robe),
            hand = new[] { wrist.X, wrist.Y, wrist.Z }
        };
        if (_phaseFrame == 1 || _phaseFrame % 6 == 0)
        {
            log.Info($"Playback 23 {stage}/{_phaseFrame} hand={local} {System.Text.Json.JsonSerializer.Serialize(PlaybackSample)}");
            if (CX.Services.Anim.AnimKnobs.Curves.V)
                File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
                    "host-data", $"{CapturePrefix}-{stage}-{_phaseFrame}.bgra"), pixels);
        }
    }

    private static int BladePixels(byte[] pixels, int x0, int y0, int x1, int y1)
    {
        int count = 0;
        for (int y = y0; y < y1; ++y)
        for (int x = x0; x < x1; ++x)
        {
            int i = 4 * (y * 640 + x), b = pixels[i], g = pixels[i+1], r = pixels[i+2];
            if (r >= 40 && b > r && g >= r && b - r <= 36) ++count;
        }
        return count;
    }
}
