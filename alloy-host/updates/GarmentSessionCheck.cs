using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Anim;
using NWNAnalog.Upgrade;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The installed elf and robe from the gameplay playback check. On reentry,
    // removing earlier animated doors changes the order of the active list.
    internal static unsafe void CheckGarment(ExtenderLog log, HookService hooks, SeamRegistry registry,
                                              DbId scene, bool churn)
    {
        var factory = (NewAurObjectFn)registry.Replacements.Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        nint world = SceneDb.SceneFacade[scene.Index];
        var doors = new Queue<Body>();
        var body = new Body();
        try
        {
            if (churn)
                for (int i = 0; i < 16; ++i)
                {
                    var door = new Body { IsItem = true };
                    doors.Enqueue(door);
                    AppendPiece(factory, door, scene.Value, scene, world, "t_door01", "", 1, false, "", false, "", -1, false);
                    SetPlacementKind(door.Root, 10);
                    PoseBody(door, new(1, i + 1, 0), Quaternion.Identity);
                    KindCheck(DbAnim.PlayAnimation(door.Root, "closed", 1, 0, 0) != 0, "door animation");
                }
            AppendPiece(factory, body, scene.Value, scene, world, "pme0", "", 1, false, "", false, "", -1, false);
            AppendPiece(factory, body, scene.Value, scene, world, "pme0_robe005", "", 1, true, "", false, "", 0, false);
            PoseBody(body, new(2, 2, -.34f), Quaternion.Identity);
            DbId root = body.Root, robe = body.Pieces[1];
            KindCheck(SceneDb.ObjAttachTo[robe.Index] == root && !DbAnim.Grafted(robe.Index) &&
                (SceneDb.ObjFlags[robe.Index] & ObjFlag.Creature) == 0, "robe ownership");
            var source = new PoseSessionCheck.Subject(scene, root, garment: robe);
            PoseInputs.Attach(log, hooks, source);
            try
            {
                RustHost.TakePoseCheck();
                int matches = 0, frames = 0, followed = 0;
                bool robeFirst = false;
                float y = 2;
                foreach (var (clip, ticks) in new[] { ("pause1", 8), ("walk", 24), ("pause1", 12) })
                {
                    source.Walking = clip == "walk";
                    foreach (var piece in body.Pieces)
                        KindCheck(DbAnim.PlayAnimation(piece, clip, 1, 0, 0) != 0, $"garment {piece} {clip}");
                    for (int tick = 0; tick < ticks; ++tick)
                    {
                        if (churn && frames is >= 4 and < 36 && frames % 2 == 0) FreePieces(doors.Dequeue());
                        if (source.Walking) PoseBody(body, new(2, y += .032f, -.34f), Quaternion.Identity);
                        source.FirstRead = default;
                        AnimateScene(world, .016f);
                        PoseInputs.Check();
                        var stats = RustHost.TakePoseCheck();
                        ++frames;
                        followed += stats.Followed;
                        if (stats.Followed != 1 || source.GarmentReads == 0)
                        {
                            DbAnim.GetAnimation(robe, clip, out float at, out _);
                            throw new InvalidDataException($"CX robe churn={churn} frame={frames} wearer={stats.Steps} " +
                                $"followed={stats.Followed} garmentReads={source.GarmentReads} clip={clip} at={at}");
                        }
                        robeFirst |= source.FirstRead == robe;
                        if (frames is 1 or 5)
                            Console.WriteLine($"CX robe input churn={churn} frame={frames} robeFirst={source.FirstRead == robe} " +
                                $"behavior={DbAnim.Behavior(robe)} wearer={stats.Steps} followed={stats.Followed}");
                        matches += CheckGarmentPose(root, robe, frames);
                        KindCheck(stats.Steps == 1, "missing or repeated wearer pose");
                    }
                }
                KindCheck(!churn || robeFirst, "door removal never exercised robe-first order");
                PoseInputs.Retire(robe);
                source.GarmentRetired = true;
                AnimateScene(world, .016f);
                PoseInputs.Check();
                KindCheck(RustHost.TakePoseCheck() is { Steps: 1, Followed: 0 }, "retired garment still posing");
                PoseInputs.Retire(root);
                source.Withdrawn = true;
                AnimateScene(world, .016f);
                PoseInputs.Check();
                KindCheck(RustHost.TakePoseCheck() is { Steps: 0, Followed: 0 }, "retired wearer still posing");
                Console.WriteLine($"CX robe churn={churn} frames={frames} followed={followed} matches={matches} retired=clean");
            }
            finally { PoseInputs.Release(source); }
        }
        finally
        {
            FreePieces(body);
            while (doors.TryDequeue(out var door)) FreePieces(door);
        }
        KindCheck(body.Pieces.All(id => !SceneDb.Objects.Valid(id)), "retained garment");
    }
}
