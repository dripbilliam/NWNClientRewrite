using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Anim;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class PoseSessionCheck
{
    // Run last in this isolated process. Stock startup installs its DB ray
    // before testing the original-game build and has no session shutdown.
    internal static unsafe void WithoutGame(ExtenderLog log, HookService hooks)
    {
        if (!CX.Alloy.Renderer.On || RustHost.AnimPoseArmed() || RustHost.AnimSceneRayArmed() ||
            DbAnim.PoseBefore != null || DbAnim.PoseAfter != null)
            throw new InvalidDataException("Unexpected owner before the stock pose control.");
        try
        {
            new PoseService().Initialize(log, hooks);
            Console.WriteLine($"CX pose original DB={PoseRig.Db} ray={RustHost.AnimSceneRayArmed()} " +
                $"armed={RustHost.AnimPoseArmed()} before={DbAnim.PoseBefore != null} after={DbAnim.PoseAfter != null}");
            if (!PoseRig.Db || !RustHost.AnimSceneRayArmed() || RustHost.AnimPoseArmed() ||
                DbAnim.PoseBefore != null || DbAnim.PoseAfter != null)
                throw new InvalidDataException("Recheck whether upstream now supports standalone poses.");
        }
        finally
        {
            RustHost.AnimSceneRaySetDb(false, 0, 0, 0);
            RustHost.AnimRigSetDb(false, 0, 0);
        }
    }

    internal sealed class Subject(DbId scene, DbId root, bool running = false, DbId garment = default) : IStandalonePoseSource
    {
        public DbId Scene => scene;
        public DbId Player => root;
        public int CreatureCount => 1;
        public int Reads, PlayerReads, GarmentReads;
        internal DbId FirstRead;
        internal bool Withdrawn, Walking, Reject, GarmentRetired;
        internal int Footfalls;
        internal Action<DbId>? OnLanding;

        DbId IStandalonePoseSource.Player { get { PlayerReads++; return Withdrawn ? default : Player; } }

        public bool TryActor(DbId obj, out StandalonePoseActor actor)
        {
            Reads++;
            if (!garment.IsNull)
            {
                if (FirstRead.IsNull && (obj == root || obj == garment)) FirstRead = obj;
                if (obj == garment) GarmentReads++;
            }
            if (Reject) throw new InvalidDataException("Actor input control.");
            actor = running
                ? new(root, 16, 4, 2f, 3.375f, 1, false, true, 1000, 1000, 16, OnLanding == null ? 2 : 9, 9, 0)
                : new(root, garment.IsNull ? 6 : 1, Walking ? 2 : 0, 2f, 4f, Walking ? 1 : 0, false, Walking, 1000, 1000, 16, 2, 3, 0);
            return !Withdrawn && (obj == root || (!garment.IsNull && obj == garment && !GarmentRetired));
        }

        public void Footfall(DbId body)
        {
            if (!Walking || body != root) throw new InvalidDataException("Unexpected step owner.");
            Footfalls++;
            OnLanding?.Invoke(body);
        }
    }

    internal static unsafe void Exercise(ExtenderLog log, HookService hooks, SeamRegistry registry, DbId scene, DbId gui, nint world)
    {
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        nint shell;
        fixed (byte* model = "pmh0\0"u8) shell = create((nint)model, 0, 0);
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("No installed player model.");
        var source = new Subject(scene, obj);
        try
        {
            ((delegate* unmanaged<nint, int, void>)LiveArea.GobSlot(shell, 34))(shell, EngineLayout.GobKindCreature);
            ((delegate* unmanaged<nint, void>)LiveArea.GobSlot(shell, 67))(shell);
            ObjectSlots.JoinScene(obj, shell, scene, world);
            LiveArea.PoseRoot(obj, new Vector3(2, 2, -.34f), Quaternion.Identity);
            WindSessionCheck.Original(log, hooks, obj, world);
            WindSessionCheck.Bind(log, scene, gui, obj, world);
            PoseInputs.Attach(log, hooks, source);
            try
            {
                try { PoseInputs.Attach(log, hooks, source); throw new InvalidDataException("Duplicate pose admission."); }
                catch (InvalidOperationException e) when (e.Message == "Pose service already active.") { }
                if (!PoseInputs.Live(obj) || DbAnim.PlayAnimation(obj, "pause1", 1, 0, 0) == 0)
                    throw new InvalidDataException("Player could not play pause1.");
                PoseService.Bones bones = default;
                PoseRig.FindBones(obj, RigMap.Stock, ref bones);
                if (!bones.Legs) throw new InvalidDataException("The live model has no legs.");
                for (int i = 0; i < 8; ++i)
                {
                    LiveArea.AnimateScene(world, .016f);
                    PoseInputs.Check();
                }
                DbAnim.GetAnimation(obj, "pause1", out float at, out _);
                var idle = RustHost.TakePoseCheck();
                Console.WriteLine($"CX pose actor model=pmh0 time={at} reads={source.Reads} player={source.PlayerReads} " +
                    $"ik={AnimKnobs.FootIk.V} steps={idle.Steps} rays={idle.Rays} tile={idle.Tiles}");
                if (at <= 0 || source.Reads == 0 || source.PlayerReads == 0 ||
                    idle.Steps != 8 || idle.Tiles < 2 || idle.Placeables != 0)
                    throw new InvalidDataException("Missing CX foot contacts on the installed terrain.");
                if (DbAnim.PlayAnimation(obj, "walk", 1, 0, 0) == 0)
                    throw new InvalidDataException("Player could not walk.");
                source.Walking = true;
                for (int i = 1; i <= 24; i++)
                {
                    LiveArea.PoseRoot(obj, new Vector3(2, 2 + i * .032f, -.34f), Quaternion.Identity);
                    LiveArea.AnimateScene(world, .016f);
                    PoseInputs.Check();
                }
                DbAnim.GetAnimation(obj, "walk", out float walk, out _);
                var moving = RustHost.TakePoseCheck();
                Console.WriteLine($"CX pose walk time={walk} steps={moving.Steps} rays={moving.Rays} " +
                    $"tile={moving.Tiles} strided={moving.Strided} unvoiced={source.Footfalls}");
                if (walk <= 0 || moving.Steps != 24 || moving.Tiles < 2 || moving.Strided < 1)
                    throw new InvalidDataException("No native stride on installed walk.");
                PoseInputs.Retire(obj);
                source.Withdrawn = true;
                LiveArea.AnimateScene(world, .016f);
                PoseInputs.Check();
                if (RustHost.TakePoseCheck() is not { Steps: 0, Rays: 0 })
                    throw new InvalidDataException("Retired actor still participating.");
                source.Reject = true;
                LiveArea.AnimateScene(world, .016f);
                try { PoseInputs.Check(); throw new InvalidDataException("Actor callback failure lost."); }
                catch (InvalidOperationException e) when (e.InnerException?.Message == "Actor input control.")
                { Console.WriteLine("CX pose callback failure surfaced after the native step."); }
            }
            finally { PoseInputs.Release(source); }
            Unvoiced(log, hooks, scene, world, create);
            WindSessionCheck.BeforeRemoval(obj, world);
        }
        finally { ObjectSlots.DestroyRecord(obj); }
        if (PoseInputs.PlayerModel != 0 || PoseInputs.Live(obj) || SceneDb.Objects.Valid(obj) || RustHost.AnimPoseArmed() ||
            RustHost.AnimSceneRayArmed() || DbAnim.PoseBefore != null || DbAnim.PoseAfter != null)
            throw new InvalidDataException("Actor session was not released.");
        Console.WriteLine("CX pose detached with no live actor or callbacks.");
    }

    // Same installed Curst Swordsman as footfall_gait_check. This run has
    // no authored snd_footstep. Only the CX pose service can report a landing.
    internal static unsafe void RunContacts(ExtenderLog log, HookService hooks, SeamRegistry registry,
                                            DbId scene, nint world, Action<DbId> land)
    {
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        Unvoiced(log, hooks, scene, world, create, land);
    }

    internal static unsafe void WithPlayer(ExtenderLog log, HookService hooks, SeamRegistry registry,
                                           DbId scene, Action<DbId> visit)
    {
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        Unvoiced(log, hooks, scene, SceneDb.SceneFacade[scene.Index], create, visit: visit);
    }

    private static unsafe void Unvoiced(ExtenderLog log, HookService hooks, DbId scene, nint world,
                                       delegate* unmanaged<nint, nint, nint, nint> create, Action<DbId>? land = null,
                                       Action<DbId>? visit = null)
    {
        nint shell;
        fixed (byte* model = "c_curst\0"u8) shell = create((nint)model, 0, 0);
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("No installed Curst Swordsman.");
        var source = new Subject(scene, obj, running: true) { Walking = true, OnLanding = land };
        try
        {
            ((delegate* unmanaged<nint, int, void>)LiveArea.GobSlot(shell, 34))(shell, EngineLayout.GobKindCreature);
            ((delegate* unmanaged<nint, void>)LiveArea.GobSlot(shell, 67))(shell);
            ObjectSlots.JoinScene(obj, shell, scene, world);
            // The pre-placement stride control crosses the inlet at a fixed
            // height. Use the actual grass route of footfall_gait_check for
            // weather, following every height on the installed walkmesh.
            Vector3 Position(float y) => land == null ? new Vector3(2, y, -.34f)
                : FootstepSessionCheck.Ground(scene, new(9, y, 0)).Point;
            LiveArea.PoseRoot(obj, Position(1), Quaternion.Identity);
            PoseInputs.Attach(log, hooks, source);
            try
            {
                if (!PoseInputs.Live(obj) || DbAnim.PlayAnimation(obj, "crun", 1, 0, 0) == 0)
                    throw new InvalidDataException("Curst Swordsman could not play crun.");
                if (visit != null)
                {
                    LiveArea.AnimateScene(world, 1f / 60);
                    PoseInputs.Check();
                    if (source.PlayerReads == 0 || source.Reads == 0 || source.Player != obj ||
                        !SceneDb.SceneIsWorld[scene.Index] || SceneDb.ObjScene[obj.Index] != scene)
                        throw new InvalidDataException("Missing live world player for the window.");
                    visit(source.Player);
                    if (!PoseInputs.Live(obj) || SceneDb.ObjScene[obj.Index] != scene)
                        throw new InvalidDataException("The window retired its source creature.");
                    PoseInputs.Retire(obj);
                    source.Withdrawn = true;
                    if (PoseInputs.PlayerModel != 0) throw new InvalidDataException("Withdrawn player still owns character detail.");
                    RustHost.TakePoseCheck();
                    return;
                }
                RustHost.TakePoseCheck();
                for (int tick = 1; tick <= 132; tick++)
                {
                    LiveArea.PoseRoot(obj, Position(1 + tick * (3.375f / 60)), Quaternion.Identity);
                    LiveArea.AnimateScene(world, 1f / 60);
                    PoseInputs.Check();
                }
                var moving = RustHost.TakePoseCheck();
                int contacts = source.Footfalls;
                Console.WriteLine($"CX pose c_curst crun steps={moving.Steps} tile={moving.Tiles} " +
                    $"strided={moving.Strided} unvoiced={contacts}");
                if (moving.Steps != 132 || moving.Tiles < 2 || moving.Strided < 1 || contacts < 2)
                    throw new InvalidDataException("No repeated native touchdown on the installed unvoiced run.");
                PoseInputs.Retire(obj);
                source.Withdrawn = true;
                for (int tick = 0; tick < 20; tick++)
                {
                    LiveArea.AnimateScene(world, 1f / 60);
                    PoseInputs.Check();
                }
                if (source.Footfalls != contacts || RustHost.TakePoseCheck() is not { Steps: 0, Rays: 0 })
                    throw new InvalidDataException("Retired Curst Swordsman still stepping.");
            }
            finally { PoseInputs.Release(source); }
        }
        finally { ObjectSlots.DestroyRecord(obj); }
    }

    internal static void Ground(DbId scene, nint world)
    {
        if (RustHost.AnimPoseArmed() || RustHost.AnimSceneRayArmed())
            throw new InvalidDataException("An earlier pose session survived.");
        try
        {
            SceneRay.Init();
            nint live = RustHost.AnimSceneRayWorldScene();
            bool armed = RustHost.AnimSceneRayArmed();
            Console.WriteLine($"CX pose ray armed={armed} current={world == live} " +
                $"renderer={CX.Alloy.Renderer.On} scene={Facade.SceneId(world) == scene}");
            Vector3 high = new(2, 2, 8), low = new(2, 2, -8);
            bool down = SceneRay.DbCast(world, high, low, 0, out var hit, out var obj, statics: true);
            Console.WriteLine($"CX pose floor hit={down} at={hit} shell={obj != 0}");
            if (!armed || world != live || !down || !float.IsFinite(hit.Z) || hit.Z >= -.1f || hit.Z < -1 ||
                SceneRay.DbCast(world, high, high + Vector3.UnitZ, 0, out _, out _, statics: true))
                throw new InvalidDataException("No native pose ground on the installed terrain.");
        }
        finally { RustHost.AnimSceneRaySetDb(false, 0, 0, 0); }
        if (RustHost.AnimSceneRayArmed() || RustHost.AnimSceneRayWorldScene() != 0)
            throw new InvalidDataException("Pose rays retained the last world.");
    }
}
