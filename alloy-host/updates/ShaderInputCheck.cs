using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class ShaderInputCheck
{
    private static void Require(bool test, string reason)
    {
        if (!test) throw new InvalidDataException(reason);
    }

    private static void Refused<T>(Action action) where T : Exception
    {
        try { action(); }
        catch (T) { return; }
        throw new InvalidOperationException("Unexpectedly accepted an invalid shader owner or input.");
    }

    private static RustAlloyFeatTerms Read()
    {
        AlloyRenderer.FeatureTerms(1280, 800, out var terms);
        return terms;
    }

    private static void CheckEmpty()
    {
        Require(WorldShaderInputs.CameraOwner == null && !AlloyRenderer.HasRuntime &&
            (Read().Has & (RustHost.FeatHasTarget | RustHost.FeatHasRuntime | RustHost.FeatHasKeyhole |
                           RustHost.FeatHasScript)) == 0, "CX retained a shader table or runtime.");
    }

    private static void Exercise(TargetStageCheck target, DbId scene, DbId camera, DbId actor, DbId stale, int spell)
    {
        WorldShaderInputs.BindWorldInputs(camera);
        try
        {
            var input = WorldShaderInputs.CameraOwner ?? throw new InvalidOperationException("Missing camera owner.");
            Refused<InvalidOperationException>(() => WorldShaderInputs.BindWorldInputs(camera));
            Refused<InvalidOperationException>(() => AlloyRenderer.ReleaseStandaloneShaderInputs(stale));
            WorldShaderInputs.UnbindWorldInputs(stale);
            Require(input.Id == camera && !AlloyRenderer.HasRuntime, "Unexpected camera owner.");
            Require(input.Integers.All(x => x == 0) && input.Floats.All(x => x == 0) &&
                input.Point.All(x => x == 0) && input.Vectors.All(x => x == default), "A new camera inherited shader inputs.");
            Refused<InvalidOperationException>(() => WorldShaderInputs.HostKeyhole(stale, 0, 0, 1, 1, 4, 2, .75));
            Refused<InvalidDataException>(() => WorldShaderInputs.HostKeyhole(camera, 2, 0, 1, 1, 4, 2, .75));
            Refused<InvalidDataException>(() => WorldShaderInputs.HostKeyhole(camera, 0, 0, 1, 1, 4, 2, double.NaN));
            WorldShaderInputs.HostKeyhole(camera, 0, 0, 1, 1, 4, 2, .75);
            const int slot = AlloyRenderer.ScriptableSlots - 1;
            input.Integers[AlloyRenderer.SIntBase + slot] = 73;
            input.Floats[AlloyRenderer.SFloatBase + slot] = 3.5f;
            input.Vectors[AlloyRenderer.SVecBase + slot] = Vector4.UnitY;
            Vector3 player = SceneDb.ObjPos[actor.Index], eye = DbCamera.PosOf(camera);
            Vector3 wind = new(1.25f, -.5f, .125f);
            const int flags = unchecked((int)0x80000021);
            SceneDb.CamFollow[camera.Index] = actor;
            Refused<InvalidDataException>(() => WorldShaderInputs.HostCamera(camera, -1, flags, wind));
            Refused<InvalidDataException>(() => WorldShaderInputs.HostCamera(camera, 42, flags, new(float.NaN)));
            WorldShaderInputs.HostCamera(camera, 43021, flags, wind);
            Require(AlloyRenderer.Rt.PlayerPos == default, "Host supplied the player position.");
            Refused<InvalidOperationException>(() => AlloyRenderer.ReleaseStandaloneShaderInputs(camera));
            Refused<InvalidOperationException>(() => WorldShaderInputs.HostTarget(stale, 0, 0, 0, 0, 0, default, 0, default, default));
            WorldShaderInputs.HostTarget(camera, 2, 1, 19, spell, -1, new(3, 5), 10, player, Vector4.UnitX);
            GC.Collect(2, GCCollectionMode.Forced, blocking: true, compacting: true);
            nint shell = SceneDb.CamFacade[camera.Index];
            Require(DbCamera.BuildView(camera, 0, 0, 1280, 800, 1280, 800, default, out var view) && view.Valid,
                "No CX view to drive the keyhole.");
            DbCamera.SetViewVolume(camera, view);
            DbKeyhole.WriteCameraState(shell, camera, scene);
            DbKeyhole.Write(shell, Array.Empty<int>(), 0, Array.Empty<int>(), camera);
            WorldShaderInputs.VerifyHostCamera(camera);
            var t = Read();
            target.Stage(t, input);
            uint mask = RustHost.FeatHasScript | RustHost.FeatHasTarget | RustHost.FeatHasRuntime | RustHost.FeatHasKeyhole;
            Require((t.Has & mask) == mask, $"Missing CX terms {t.Has:x}.");
            Require(t.Time == 43021 && t.Flags == flags && t.Wind == wind &&
                t.Player == player && t.CamFocus == player && t.Cam == eye && t.KeyholeCam.X > 0 &&
                float.IsFinite(t.KeyholeCam.Y), "Incorrect world terms.");
            Require(t.KeyholeDia == new Vector3(2, 4, .75f) && t.TargetSize == new Vector3(3, 5, 10) &&
                t.TargetWorld == player && t.TargetColour == Vector4.UnitX &&
                t.TargetInt[0] == 1 && t.TargetInt[5] == 1 && t.TargetInt[6] == spell &&
                t.TargetInt[7] == -1 && t.TargetInt[8] == 2, "Incorrect CX target terms.");
            Console.WriteLine($"CX camera {camera.Value} spell {spell} time {t.Time} player {t.Player} eye {t.Cam} distance/pitch {t.KeyholeCam}");
            var words = new CX.Engine.Camera(shell);
            Require(words.KeyholeState == 1 && words.KeyholeCut == player.Z + .75f, "Inactive or incorrect CX cut.");
            Require(AlloyLights.GlobalShaderParami(8) == 0 && AlloyLights.GlobalShaderParami(9) == 0 &&
                AlloyLights.GlobalShaderParamf(AlloyRenderer.KeyholeMinZ) == 0, "Unexpected original-game globals.");
            Require(KeyholeSource.Integer(stale, 8) == 0 && KeyholeSource.Scalar(stale, AlloyRenderer.KeyholeMinZ) == 0,
                "A stale camera read the new owner's settings.");
            foreach (var (free, cutscene, enabled, draw) in new[] { (0,0,0,1), (0,0,1,0), (1,0,1,1), (0,1,1,1) })
            {
                WorldShaderInputs.HostKeyhole(camera, free, cutscene, enabled, draw, 4, 2, .75);
                DbKeyhole.WriteCameraState(shell, camera, scene);
                Require(words.KeyholeState == 0, $"CX left the aperture open for {free}/{cutscene}/{enabled}/{draw}.");
                WorldShaderInputs.HostKeyhole(camera, 0, 0, 1, 1, 4, 2, -.25);
                DbKeyhole.WriteCameraState(shell, camera, scene);
                Require(words.KeyholeState == 1 && words.KeyholeCut == player.Z - .25f, "CX failed to reopen.");
            }
            Console.WriteLine($"Camera words 8,9 = {input.Integers[8]},{input.Integers[9]} cut {words.KeyholeCut} state {words.KeyholeState} after four close/reopen pairs");
            WorldShaderInputs.HostTarget(camera, 0, 0, 0, 0, 0, default, 0, default, default);
            var cancelled = Read();
            target.Stage(cancelled, input);
            for (int i = 0; i < AlloyRenderer.TgtInts; ++i)
                Require(cancelled.TargetInt[i] == 0, "Cancel retained an integer target.");
            Require(cancelled.TargetSize == default && cancelled.TargetWorld == default && cancelled.TargetColour == default &&
                cancelled.ScriptInt[slot] == 73 && cancelled.ScriptFloat[slot] == 3.5f &&
                cancelled.ScriptVecAt(slot) == Vector4.UnitY && cancelled.Player == player, "Cancellation damaged script inputs.");
            WorldShaderInputs.HostTarget(camera, 2, 1, 0, spell, -1, new(6.67f, 0), 20, player, Vector4.One);
            SceneDb.CamFollow[camera.Index] = default;
            WorldShaderInputs.HostCamera(camera, 43037, flags, wind);
            DbKeyhole.WriteCameraState(shell, camera, scene);
            Require(words.KeyholeState == 0, "The aperture survived follow withdrawal.");
            var released = Read();
            Require((released.Has & RustHost.FeatHasRuntime) == 0 && released.TargetInt[8] == 0 &&
                released.ScriptVecAt(slot) == Vector4.UnitY, "Follow withdrawal retained runtime or target.");
            SceneDb.CamFollow[camera.Index] = actor;
            WorldShaderInputs.HostCamera(camera, 43053, flags, Vector3.UnitY);
            DbKeyhole.WriteCameraState(shell, camera, scene);
            Require(Read().Time == 43053 && words.KeyholeState == 1, "Follow restoration failed.");
        }
        finally { WorldShaderInputs.UnbindWorldInputs(camera); }
        nint retired = SceneDb.CamFacade[camera.Index];
        DbKeyhole.WriteCameraState(retired, camera, scene);
        Require(new CX.Engine.Camera(retired).KeyholeState == 0, "The released owner retained camera settings.");
        CheckEmpty();
    }

    internal static void Run(ExtenderLog log)
    {
        CheckEmpty();
        var registry = new SeamRegistry { Owner = nameof(SceneProvider) };
        new SceneProvider().Register(registry);
        Require(!Facade.Built && registry.Refusals.Count == 0 &&
            Facade.Build(registry, log, census: false) >= 0, "CX record tables unavailable.");
        try
        {
            using var target = new TargetStageCheck();
            DbId previous = default;
            foreach (int spell in new[] { 58, 367 })
            {
                DbId scene = DbScene.Create("sceneWorldNWNAnalog");
                DbId camera = DbCamera.Create(FacadeParts.NewCameraObject("camera"));
                DbId actor = SceneDb.Objects.Alloc();
                Require(!scene.IsNull && !camera.IsNull && !actor.IsNull && camera != previous, "No fresh CX records.");
                nint world = Facade.Mint(FacadeKind.Scene, scene);
                nint view = Facade.Mint(FacadeKind.Camera, camera);
                try
                {
                    Require(world != 0 && view != 0, "CX scene or camera shell unavailable.");
                    DbCamera.AttachToScene(camera, scene);
                    Refused<ArgumentException>(() => WorldShaderInputs.BindWorldInputs(camera));
                    ((delegate* unmanaged<nint, int, int, int, byte, float, void>)SceneSlots.Table[6])(
                        world, 8, 8, TileBuild.EngineRing, 1, TileBuild.TileSize);
                    Require(DbScene.World() == scene, "CX did not accept the active world.");
                    DbCamera.SetPosition(camera, new(43.747f, 37.730f, 6));
                    SceneDb.ObjScene[actor.Index] = scene;
                    SceneDb.ObjPos[actor.Index] = new(43.747f, 42.730f, 1);
                    Exercise(target, scene, camera, actor, previous, spell);
                    SessionInputCheck.Run(scene);
                    if (spell == 58)
                    {
                        FrameInputCheck.Run(scene, camera);
                        FrameInputCheck.QueueGui();
                        CasterInputCheck.ShadowSlot(camera);
                        FrameInputCheck.ReadGui(log);
                    }
                }
                finally
                {
                    SceneDb.CamFollow[camera.Index] = default;
                    SceneDb.ObjScene[actor.Index] = default;
                    SceneDb.Objects.Free(actor);
                    if (view != 0) Facade.Retire(view);
                    DbCamera.Destroy(camera);
                    if (world != 0) Facade.Retire(world);
                    DbScene.Destroy(scene);
                }
                Require(!SceneDb.Scenes.Valid(scene) && !SceneDb.Cameras.Valid(camera) &&
                    !SceneDb.Objects.Valid(actor), "A CX owner survived release.");
                Refused<ArgumentException>(() => WorldShaderInputs.BindWorldInputs(camera));
                previous = camera;
            }
        }
        finally
        {
            Facade.DropTables();
            SeamShell.DropAll();
        }
        CheckEmpty();
        Console.WriteLine("World shader binding, native terms, cancellation, camera reuse and release passed.");
    }
}
