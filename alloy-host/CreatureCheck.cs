using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckCreature(long id, int frame, int count)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area)
                throw new InvalidOperationException("Expected an offscreen creature check.");
            area.CheckCreature(_vk!, _log!, checked((uint)id), frame, count);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // The presenter supplies the entire population and all pose requests.
    // Keep identities only, so this probe cannot hold a model in the cache.
    private DbId[]? _observedBodies;
    private Vector3 _initialHand;
    private float _handTravel;

    // Fixed 640x360 view. The red cloth and the raised blade occupy different
    // regions. Count each separately so a moving camera cannot pass for a swing.
    private static (int Cloth, int Blade) CreaturePixels(byte[] rgba)
    {
        int cloth = 0, blade = 0;
        for (int y = 80; y < 260; ++y)
        for (int x = 275; x < 408; ++x)
        {
            int i = 4 * (y * 640 + x), b = rgba[i], g = rgba[i + 1], r = rgba[i + 2];
            if (x < 350 && r > g + 14 && r > b + 14) ++cloth;
            if (x >= 359 && y is >= 157 and < 211 && r + g + b is > 8 and < 70) ++blade;
        }
        return (cloth, blade);
    }

    private readonly Dictionary<int, BonePalette> _idlePalettes = new();
    private bool _authoredCrowd;
    private int _idleBlade;
    private byte[]? _idleSkins;

    internal unsafe void CheckCreature(VkBackend vk, ExtenderLog log, uint id, int frame, int count)
    {
        void Check(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException($"Creature check {frame} failed. {detail}");
        }
        if (frame == -1)
        {
            Check(ActorCount == 0 && !_authoredCrowd, "late control request");
            IsolateAuthoredClips();
            _authoredCrowd = true;
            return;
        }
        Check(frame is >= 0 and <= 43 && count is 1 or 3 or 49 or 51 && ActorCount == (frame == 43 ? 0 : count), "population");
        if (frame == 0)
        {
            SetLighting(0, false, true, new(.6f), new(.6f), new(.5f, .45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 60, 85, .25f, 100);
            PresentTarget.Ensure(640, 360);
            _observedBodies = _actors.Values.SelectMany(body => body.Pieces).ToArray();
#if NWNANALOG_STANDALONE
            RustHost.TakePoseCheck();
#endif
        }
        byte[] View(Vector3 focus, Vector3 direction, float distance)
        {
            SceneDb.SceneFocus[Scene.Index] = focus;
            direction = Vector3.Normalize(direction);
            var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -direction, Vector3.UnitZ));
            return TilePixelCheck.ReadFrame(this, vk, focus + direction * distance, camera, 40);
        }
        void Save(string name, byte[] pixels) => File.WriteAllBytes(Path.Combine(
            Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!, "host-data", $"creature-{name}.bgra"), pixels);
        if (frame == 0 && count >= 49)
        {
            byte[] crowd = [];
            for (int i = 0; i < 4; i++) crowd = View(new(49, 44, .9f), new(.1f, 1, 1.3f), 36);
            Save("crowd", crowd);
            AlloyRenderer.CameraCut();
        }
        if (frame == 43)
        {
            Check(_observedBodies != null && _observedBodies.All(obj => !SceneDb.Objects.Valid(obj)),
                "at least one graft survived withdrawal");
            var empty = View(new(5, 5, 1), new(.6f, 1, .25f), 3.6f);
            Save("empty", empty);
            Check(CreaturePixels(empty).Cloth < 500, "robe pixels survived withdrawal");
            Check(ActorParts == 0 && vk.Presents == 0 && vk.Faults == 0, "retained parts or Vulkan error");
            log.Info($"Creature check removed {_observedBodies!.Length} models across {count} actors");
            return;
        }
        var wizard = BodyOf(id);
        var origin = SceneDb.ObjPos[wizard.Root.Index];
        byte[] pixels = [];
        for (int i = 0; i < (frame == 0 ? 4 : 1); ++i)
            pixels = View(origin + new Vector3(0, 0, .9f), new(.6f, 1, .25f), 3.6f);
        Check(wizard.Posed && wizard.Pieces.Count == 15 && SceneDb.ObjModel[wizard.Root.Index]?.Name == "pme0",
            "missing wizard body");
        DbId garment = wizard.Pieces[11];
        int robe = garment.Index;
        Check(SceneDb.ObjModel[robe]?.Name == "pme0_robe005" && SceneDb.ObjAttachTo[robe] == wizard.Root &&
            !DbAnim.Grafted(robe) && SceneDb.ObjSeamAppendOwner[robe].IsNull,
            "robe was composed into the wearer’s skeleton");
        if (frame >= 41)
        {
            float scale = frame == 41 ? .75f : 1, opacity = frame == 41 ? .5f : 1;
            foreach (var part in wizard.Pieces)
                Check(SceneDb.ObjTint[part.Index].W == opacity && SceneDb.HitObjAlpha[part.Index] == opacity,
                    $"disclosure mismatch for {SceneDb.ObjModel[part.Index]?.Name}");
            foreach (var piece in new[] { wizard.Root, garment })
            {
                float actual = Vector3.TransformNormal(Vector3.UnitX, SceneDb.ObjWorld[piece.Index]).Length();
                Check(Math.Abs(actual - scale) < .001f, $"expected scale {scale} on {SceneDb.ObjModel[piece.Index]?.Name}, got {actual}");
            }
            log.Info($"Creature check {frame} wearer and robe scale={scale} disclosure={opacity}");
        }
        int hand = DbAnim.PartByName(wizard.Root, "rhand");
        Check(hand >= 0, "missing right hand");
        var joint = SceneDb.PartWorld[hand].Translation;
        if (frame == 0) _initialHand = joint - origin;
        _handTravel = Math.Max(_handTravel, Vector3.Distance(_initialHand, joint - origin));
        for (int j = 0; j < 3; ++j)
        {
            int o = wizard.Pieces[12+j].Index;
            Check(SceneDb.ObjModel[o]?.Name == $"wswls_{"bmt"[j]}_011" && SceneDb.ObjAttachPart[o] == hand &&
                SceneDb.ObjAttachTo[o] == wizard.Root && Vector3.Distance(SceneDb.ObjWorld[o].Translation, joint) < .01f,
                $"misplaced sword part {j}: {SceneDb.ObjWorld[o].Translation} vs {joint}");
        }
        if (frame is 0 or 1 or 20 or 40)
        {
            string? clip = DbAnim.CurrentAnimation(wizard.Root);
            DbAnim.GetAnimation(wizard.Root, clip, out float t, out float len);
            int skinned = 0, casters = 0;
            foreach (var piece in wizard.Pieces)
            {
                int o = piece.Index, end = SceneDb.ObjPartFirst[o] + SceneDb.ObjPartCount[o];
                for (int p = SceneDb.ObjPartFirst[o]; p < end; ++p)
                {
                    int slot = SceneDb.PartSlot[p];
                    if (!AlloyRenderer.DbSlot(slot)) continue;
                    if (AlloyRenderer.SlotSkinned(slot)) ++skinned;
                    if (AlloyRenderer.CastOk(slot) && CasterPass.InList(slot)) ++casters;
                }
            }
            Save(frame.ToString(), pixels);
            var (cloth, blade) = CreaturePixels(pixels);
            if (frame == 0) _idleBlade = blade;
            Check(cloth > 3000, $"missing or distorted wizard robe ({cloth} red pixels)");
            Check(AlloyRenderer.Skinning && skinned > 0, "GPU skinning inactive");
            Check(PlayingActors == count && casters > 0 && clip == (frame == 0 ? "pause1" : "walk"),
                "playback or caster registration");
            if (frame == 40)
            {
                log.Info($"23A walk terminal t={t} pose={origin} travel={_handTravel} blade={blade} idleBlade={_idleBlade}");
                // The v0.18.6 stride solver takes the clip's reach into account.
                // Keep the two native walk traces separate from the authored control.
#if NWNANALOG_STANDALONE
                const float paced = .5305302f;
                var pose = RustHost.TakePoseCheck();
                log.Info($"Creature pose steps={pose.Steps} strided={pose.Strided} authored={_authoredCrowd}");
                Check(RustHost.AnimPoseArmed() && (_authoredCrowd
                    ? pose is { Steps: 0, Strided: 0 }
                    : pose is { Steps: > 0, Strided: > 0 }), "native stride ownership");
#else
                const float paced = .47171605f;
#endif
                Check(Math.Abs(t - (_authoredCrowd ? .6391042f : paced)) < .001f && Math.Abs(origin.Y - 5.896599f) < .001f &&
                    _handTravel > .15f, "walk clock, path or hand motion");
                Check(blade > _idleBlade + 100, $"no visible sword swing ({_idleBlade} to {blade})");
            }
            if (frame is 0 or 20 or 40)
            {
                int skins = 0;
                foreach (var actorId in new[] { id, 752u, 753u })
                {
                    if (!_actors.TryGetValue(actorId, out var body)) continue;
                    foreach (var piece in body.Pieces)
                    {
                        int o = piece.Index, end = SceneDb.ObjPartFirst[o] + SceneDb.ObjPartCount[o];
                        for (int p = SceneDb.ObjPartFirst[o]; p < end; ++p)
                        {
                            int slot = SceneDb.PartSlot[p], recipe = SceneDb.PartRecipe[p];
                            var skin = DbAnim.PartSkin(p);
                            if (skin == null) continue;
                            Check(recipe >= 0 && (DrawRecipe.Flags(recipe) & RecipeFlag.Skinned) != 0 &&
                                MeshArena.IsSkinned(MeshArena.PubFormat(DrawRecipe.Range(recipe))) &&
                                SceneDb.PartBoneBase[p] >= 0 && SceneDb.PartEnabled[p] && !SceneDb.PartMerged[p] &&
                                AlloyRenderer.DbSlot(slot) && AlloyRenderer.SlotSkinned(slot),
                                $"missing GPU skin on {SceneDb.ObjModel[o]?.Name}");
                            ++skins;
                            BonePalette bones = default;
                            Check(DbAnim.SkinPalette(p, &bones), "skin solve");
                            if (frame == 0) _idlePalettes.Add(p, bones);
                            var start = _idlePalettes[p];
                            float change = 0, offset = 0;
                            for (int b = 0; b < AlloyRenderer.BoneCount; b++)
                            {
                                offset = Math.Max(offset, bones[b].Translation.Length());
                                change = Math.Max(change, Vector3.Distance(bones[b].Translation, start[b].Translation));
                            }
                            Check(float.IsFinite(offset) && (frame != 40 || change > .04f), "invalid or stationary palette");
                            if (actorId == id)
                            {
                                DbAnim.GetAnimation(piece, clip, out float robeTime, out _);
                                log.Info($"23A walking skin {frame} body={t} robe={robeTime} offset={offset} cloth={cloth}");
                                if (!_authoredCrowd)
                                {
                                    int matched = CheckGarmentPose(body.Root, piece, frame);
                                    log.Info($"23A crowd compared {matched} robe joints at frame {frame}");
                                }
                                Check(o == robe && offset < (_authoredCrowd ? .4f : .5f) &&
                                    Math.Abs(t - robeTime) < .0003f && DbAnim.CurrentAnimation(piece) == clip,
                                    $"wrong robe palette or clip ({offset}, {DbAnim.CurrentAnimation(piece)})");
                            }
                            log.Info($"Creature skin {frame} {actorId} {SceneDb.ObjModel[o]?.Name} delta={change} offset={offset} vertices={skin.Weights.Length} base={SceneDb.PartBoneBase[p]} slot={slot} clip={DbAnim.CurrentAnimation(piece)}");
                        }
                    }
                }
                Check(skins == (count is 3 or 51 ? 3 : 1), "missing installed skin");
                log.Info($"Creature skin {frame} {DbAnim.SkinPeriod()}");
                if (count is 3 or 51)
                {
                    AlloyRenderer.CameraCut();
                    var pair = View(new(14.5f, origin.Y, 1), new(.1f, 1, .25f), 5.8f);
                    Save($"skins-{frame}", pair);
                    if (frame == 0) _idleSkins = pair;
                    if (frame == 40)
                    {
                        // Both figures rise above the distant edge of the floor.
                        // Compare this fixed backdrop to avoid counting terrain motion.
                        foreach (int x0 in new[] { 55, 460 })
                        {
                            int visible = 0, changed = 0;
                            for (int y = 60; y < 156; y++)
                            for (int x = x0; x < x0 + 120; x++)
                            {
                                int i = (640 * y + x) * 4;
                                if (pair[i] + pair[i+1] + pair[i+2] > 24) ++visible;
                                if (Math.Abs(pair[i] - _idleSkins![i]) + Math.Abs(pair[i+1] - _idleSkins[i+1]) +
                                    Math.Abs(pair[i+2] - _idleSkins[i+2]) > 35) ++changed;
                            }
                            log.Info($"Creature skin {frame} x={x0} visible={visible} changed={changed}");
                            Check(visible > 300 && changed > 100, $"missing creature or motion in view at x={x0}");
                        }
                    }
                    AlloyRenderer.CameraCut();
                }
            }
            log.Info($"Creature check {frame} bodies={ActorCount} pieces={ActorPieces} resident={ActorParts} playing={PlayingActors} moves={ActorMoves} cloth={cloth} blade={blade} skinning={AlloyRenderer.Skinning} wizardSkinned={skinned} casters={casters} clip={clip} time={t}/{len} pos={origin} joint={joint} travel={_handTravel}");
            Check(_observedBodies != null && _observedBodies.SequenceEqual(_actors.Values.SelectMany(body => body.Pieces)),
                "body or equipment was replaced during a walk");
        }
    }
}
