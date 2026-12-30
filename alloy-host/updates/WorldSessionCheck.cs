using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics;
using CX.Services.DayNight;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// One installed placeable, a native scene, camera and window. CX registers
// the view, drives its frame phases and presents to the hidden test window.
internal static unsafe class WorldSessionCheck
{
    private static void CheckDriveScope()
    {
        if (LoadingDrive.Borrow([], 0) != null || LoadingDrive.Current != null)
            throw new InvalidDataException("No keyboard published drive inputs.");
        void Reject(int[] slots, int walk)
        {
            try { using var invalid = LoadingDrive.Borrow(slots, walk); }
            catch (InvalidDataException) when (LoadingDrive.Current == null) { return; }
            throw new InvalidDataException("Malformed movement state was accepted.");
        }
        Reject([], 1);
        Reject(new int[5], 0);
        Reject(new int[7], 0);
        Reject([0, 0, 0, -1, 0, 0], 0);
        Reject(new int[6], 2);
        // Rejection of a second owner must preserve the first input until unwind.
        try
        {
            using var first = LoadingDrive.Borrow([1, 0, 0, 0, 0, 0], 0);
            try { using var second = LoadingDrive.Borrow(new int[6], 1); }
            catch (InvalidOperationException e) when (e.Message == "Nested loading drive input.")
            {
                if (LoadingDrive.Current == first && first!.DriveKeys[0] == 1 && first.DriveWalk == 0)
                    throw new OperationCanceledException();
            }
            throw new InvalidDataException("Nested frame stole the movement input.");
        }
        catch (OperationCanceledException)
        {
            if (LoadingDrive.Current != null) throw new InvalidDataException("Cancelled drive input still borrowed.");
        }
        Console.WriteLine("CX loading drive scope released on cancellation, invalid input rejected.");
    }

    internal static void Run(SessionCatalog source, ExtenderLog log, HookService hooks, bool reentry = false)
    {
        TextRig.Init(log);
        if (!TextRig.Ready) throw new InvalidDataException("Missing native font atlas for the loading cover.");
        if (!reentry) GuiNoticeCheck.Run(log);
        LiveClient.BindSceneObjects();
        var registry = new SeamRegistry { Owner = nameof(SceneProvider) };
        new SceneProvider().Register(registry);
        registry.Owner = nameof(ObjectSlots);
        new ObjectSlots().Register(registry);
        registry.Owner = nameof(ObjectFns);
        new ObjectFns().Register(registry);
        bool syncArt = Environment.GetEnvironmentVariable("NWNANALOG_CHECK_NWSYNC_ART") == "1";
        string art = syncArt ? (reentry ? "ls_loader" : "ls_arelith") : "ls_load";
        TexId panelImage = default;
        if (Facade.Built || registry.Refusals.Count != 0 || Facade.Build(registry, log, census: false) < 0)
            throw new InvalidDataException("Missing CX scene services.");
        try
        {
            LiveClient.AttachMaterialFeed(log);
            source.InstallModels();
            ObjectFns.ResourcePresent = source.HasModel;
            foreach (var afterBuild in registry.AfterBuild) afterBuild();
            if (!reentry) PreviewLightCheck.CheckViewport(log, registry);
            if (!reentry) LiveArea.CheckInstalledEditor();
            CasterPass.ShadowObservation.BeginArea();
            var refusals = LightmapBake.LoadRefusals;
            LightmapBake.BeginAreaLoad();
            LightmapBake.FinishAreaLoad(false);
            if (LightmapBake.LoadRefusals != refusals + 1 || LightmapBake.Held || LightmapBake.SetHash != 0)
                throw new InvalidDataException("CX did not refuse the cancelled area.");
            LightmapBake.BeginAreaLoad();
            LoadingBarCheck.Run(source, registry, (gui, panel, bar, finish) =>
                panelImage = Draw(source, log, hooks, registry, reentry, gui, panel, bar, finishLoading: finish, art: art));
            // Verify after presentation so the assertion cannot open the store for the panel.
            if (syncArt)
            {
                ushort type = TexLoad.CatalogRaster(source, art);
                if (type != (reentry ? 3 : 2033) || source.FileLocation(art, type).Kind != TexLoadRead.KindNwSync)
                    throw new InvalidDataException($"CX did not select the installed NWSync artwork {art}.");
            }
            if (LightmapBake.LoadRefusals != refusals + 1)
                throw new InvalidDataException("CX refused the successful load.");
            if (ShaderResource.FreshLooseOverride != null || VanillaShader.Winner.Content != null)
                throw new InvalidDataException("Unexpected shader test input.");
            string active = Unseen.Worn();
            string? file = ShaderResource.Override(Unseen.LookRef, log);
            int before = source.ShaderRequests + source.ShaderLocations;
            string? repeat = ShaderResource.Override(Unseen.LookRef, log);
            int reads = source.ShaderRequests + source.ShaderLocations - before;
            var location = source.FileLocation(Unseen.LookRef, ShaderResource.ResTypeShd);
            string? stage = VanillaShader.ChainText(Unseen.LookRef);
            bool content = VanillaShader.FromContent(Unseen.LookRef);
            string? worn = Unseen.LookFile(log);
            TexRegistry.CheckCatalogAccess();
            Console.WriteLine($"CX shader catalog up={ShaderResource.ChainUp} file={file?.Length} stage={stage?.Length} " +
                $"content={content} worn={worn?.Length} kind={location.Kind} repeatedReads={reads}");
            if (file == null || !file.Contains("#pragma cx_silhouette opacity 41") || stage != file ||
                repeat != file || reads != 0 || location.Kind != TexLoadRead.KindLoose ||
                !ShaderResource.ChainUp || worn != file || !content ||
                active != Unseen.LookText(file) || active == Unseen.LookText(null))
                throw new InvalidDataException("CX failed to recognize the active silhouette catalog.");
            // Check the Rust cache on a name the world never requested. The
            // first miss for each module must reach its own native catalog.
            before = source.ShaderLocations;
            for (int i = 0; i < 2; ++i)
                if (ShaderResource.Override("cx_absentshader", log) != null)
                    throw new InvalidDataException("Missing shader resolved.");
            if (source.ShaderLocations != before + 1 || VanillaShader.FromContent("cx_absentshader"))
                throw new InvalidDataException($"Missing shader lookups expected 1, got {source.ShaderLocations - before}.");
            TexRegistry.CheckCatalogAccess();
            foreach (string name in new[] { "fsfbpostpr", "inc_standard", "inc_target" })
            {
                byte[]? installed = source.Read(name, ShaderResource.ResTypeShd);
                // The retail KEY containing inc_target is optional in mount_install.
                if (installed == null && name == "inc_target") continue;
                var text = VanillaShader.ChainText(name);
                if (installed == null || string.IsNullOrEmpty(text) ||
                    text != System.Text.Encoding.UTF8.GetString(installed).TrimStart('\uFEFF') ||
                    VanillaShader.FromContent(name) || ResLocate.WinningKind(name, ShaderResource.ResTypeShd) != TexLoadRead.KindBif)
                    throw new InvalidDataException($"Incorrect installed shader selection for {name}.");
                Console.WriteLine($"CX installed shader {name} matched {installed.Length} bytes.");
            }
            TexRegistry.CheckCatalogAccess();
            if (Unseen.LookFile(log) != file)
                throw new InvalidDataException("CX dropped the active silhouette on a repeated request.");
            if (reentry)
            {
                CheckDriveScope();
                // Exercise a held slot with no new key-down for the cover to consume.
                foreach (string drive in new[] { "strafe", "walk" })
                {
                    LightmapBake.BeginAreaLoad();
                    LoadingBarCheck.Run(source, registry, (gui, panel, bar, finish) =>
                        Draw(source, log, hooks, registry, reentry, gui, panel, bar, drive: drive, finishLoading: finish));
                }
                // Travel, then disconnect before the destination's first presentation.
                int previous = AlloyRenderer.FrameSeq;
                // The installed area has no NUI, modal dialogs, keyboard editor,
                // target cursor or radial menu in this trial. Deliver real CX
                // window inputs after acknowledgement and before the first draw.
                foreach (string action in new[] { "key", "Escape", "click" })
                {
                    LightmapBake.BeginAreaLoad();
                    LoadingBarCheck.Run(source, registry, (gui, panel, bar) =>
                    {
                        Draw(source, log, hooks, registry, reentry, gui, panel, bar, leaveDuringHold: true);
                        if (!LightmapBake.Held || !LoadScreen.PanelUp || UiHost.HasPointerGrab)
                            throw new InvalidDataException("Expected an active loading cover before input.");
                        bool spent;
                        if (action == "click")
                            spent = LightmapBake.LoadingButton(1, true, 47, 52, new UiInputService.PointerUnder(false, false, false));
                        else
                            spent = LightmapBake.LoadingKey(action == "Escape" ? 27u : 'w', 0,
                                new UiInputService.EscUnder(false, false, 0));
                        Console.WriteLine($"CX loading input {action} spent={spent} held={LightmapBake.Held} grab={UiHost.HasPointerGrab}");
                        if (LightmapBake.Held || spent != (action != "key") || UiHost.HasPointerGrab != (action == "click"))
                            throw new InvalidDataException("CX did not handle the loading input.");
                    });
                    if (action == "click")
                    {
                        var under = new UiInputService.PointerUnder(false, false, false);
                        if (LightmapBake.LoadingButton(3, false, 50, 54, under) || !UiHost.HasPointerGrab ||
                            !LightmapBake.LoadingButton(1, false, 50, 54, under) || UiHost.HasPointerGrab ||
                            LightmapBake.LoadingButton(1, false, 50, 54, under))
                            throw new InvalidDataException("CX lost the matching release after withdrawing the panel.");
                        Console.WriteLine("CX loading click release consumed after panel retirement.");
                    }
                    if (LightmapBake.LoadingInputOwner(0, true) || LightmapBake.LoadingInputOwner(1, false) ||
                        AlloyRenderer.FrameSeq != previous) throw new InvalidDataException("Input retained ownership or created a frame.");
                }
                LightmapBake.BeginAreaLoad();
                LoadingBarCheck.Run(source, registry, (gui, panel, bar) => Draw(source, log, hooks, registry, reentry, gui, panel, bar, leaveDuringHold: true));
                if (!LightmapBake.Held || previous != AlloyRenderer.FrameSeq)
                    throw new InvalidDataException("Expected to leave during the destination's loading hold.");
            }
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"CX world check failed before retirement: {error}");
            throw;
        }
        finally
        {
            try
            {
                Console.WriteLine($"CX world release objects={SceneDb.Objects.Live} textures={TexRegistry.Note()}");
                var casting = RustHost.CasterSnapshot();
                Console.WriteLine($"CX shadow departure before slot={casting.FrameSeq} " +
                    $"views={CasterPass.LastViews} sun={CasterPass.CascadeCount} cubes={CasterPass.CubeCount}");
                int seq = AlloyRenderer.FrameSeq;
                ServerReceiverCheck.CheckDeparture(log, reentry, () =>
                {
                    if (!TextureRetirement.LeaveModule() || AlloyRenderer.RetireStandaloneModule() ||
                        GameGate.InModule || seq != AlloyRenderer.FrameSeq)
                        throw new InvalidDataException("CX must retire one module without advancing the frame.");
                });
                CasterPass.ShadowObservation.EndArea();
                DbFeed.FoldFrame();
                BeamSessionCheck.Retired();
                LightmapBake.ReleaseIdle();
                if (LightmapBake.VkLivePages != 0 || LightmapBake.SetHash != 0 ||
                    !CasterPass.VkBakeCubes.IsNull || LightmapBake.Held)
                    throw new InvalidDataException("CX kept the area light set, pages, hold or scratch cubes.");
                RustHost.LoadBarState(out bool active, out bool skip, out _);
                if (active || skip) throw new InvalidDataException("CX retained the loading bar after departure.");
                if (reentry) Console.WriteLine("CX departure during loading hold verified.");
                GrassField.RequireNoGrassResult();
                Console.WriteLine($"CX module retired once at frame {seq}.");
                var retired = RustHost.CasterSnapshot();
                Console.WriteLine($"CX shadow departure after slot={retired.FrameSeq} " +
                    $"views={CasterPass.LastViews} sun={CasterPass.CascadeCount} cubes={CasterPass.CubeCount}");
                if (retired.FrameSeq != casting.FrameSeq || retired.Armed == 0 ||
                    retired.CascadeStamp != -1 || retired.CubeStamp != -1 || retired.CoverStamp != -1 ||
                    CasterPass.CoverFresh || CasterPass.CascadesFresh || CasterPass.CubesFresh || CasterPass.LastViews != 0 ||
                    CasterPass.CascadeCount != 0 || CasterPass.CubeCount != 0)
                    throw new InvalidDataException("CX retained shadow views or stepped a pass after module exit.");
            }
            finally
            {
                ObjectFns.ResourcePresent = ModelFeed.Present;
                if (ReferenceEquals(ModelCache.Source, source)) ModelCache.SetSource(null);
                Facade.DropTables();
                SeamShell.DropAll();
            }
        }
        if (SceneDb.Scenes.Live != 0 || SceneDb.Cameras.Live != 0 || SceneDb.Objects.Live != 0 ||
            SceneDb.Lights.Live != 0 || DbInputs.LightCount != 0 || ModelCache.Resident != 0 || TexRegistry.InFlight != 0 || ScreenOwner.Owned)
            throw new InvalidDataException("World session retained resources.");
        if (syncArt)
        {
            if (panelImage.IsNull || TexRegistry.Valid(panelImage))
                throw new InvalidDataException($"CX did not retire the NWSync loading image {art}.");
            Console.WriteLine($"CX loading art NWSync {art} {(reentry ? "TGA" : "DDS")} resident=true presented=true retired=true");
        }
    }

    internal static void WaitForCatalog()
    {
        var frames = FrameRegistry.Global;
        long deadline = Environment.TickCount64 + 15000;
        while (true)
        {
            frames.Run(FramePhase.Start);
            if (!AlloyGate.Alloy) throw new InvalidDataException(AlloyGate.Reason);
            TexRegistry.CheckCatalogAccess();
            if (TexRegistry.InFlight == 0 && TexRegistry.FastInFlight == 0) break;
            FramePump.RunDeferred();
            if (Environment.TickCount64 > deadline) throw new TimeoutException(TexRegistry.Note());
            Thread.Sleep(1);
        }
    }

    // Installed TTR01 tile 50 uses a height transition of five. The terrain
    // is a grid tile, with a separate WOK on installations that provide one.
    private static void PlaceGrassTile(DbId scene, nint world)
    {
        const string name = "ttr01_g01_01";
        TileBuild.SetTileset(5f, "TTR01");
        var pos = TileBuild.CellPos(0, 0, 0);
        var model = ModelCache.Acquire(name, out string? why) ?? throw new InvalidDataException(why);
        try
        {
            if (model.Nodes.Any(n => n.Reference is { Model.Length: > 0 }))
                throw new InvalidDataException("The grass test tile now requires child model ownership.");
            int tile = TileBuild.PlaceWithRing(scene, model, pos, 0, 0);
            if (tile < 0 || TileBuild.At(scene, pos) != tile || !SceneDb.Objects.Valid(SceneDb.TileObj[tile]))
                throw new InvalidDataException($"CX rejected {name}.");
        }
        finally { ModelCache.Release(model); }
        ((delegate* unmanaged<nint, void>)SceneSlots.Table[25])(world);
        DbAnim.Settle();
        DbFeed.FoldFrame();
        MeshArena.Pump();

        int surfaces = 0, parts = 0;
        for (int p = 0; p < SceneDb.Parts.High; ++p)
        {
            if (!SceneDb.Parts.LiveAt(p) || !SceneDb.PartEnabled[p] || SceneDb.PartKindOf[p] != PartKind.Aabb) continue;
            GrassField.MeshDefHas(p, scene, out bool eligible);
            if (!eligible) continue;
            if (SceneDb.PartReveal[p] <= 0 || SceneDb.PartRadius[p] <= 0)
                throw new InvalidDataException("The installed grass surface is hidden or empty.");
            ++parts;
            foreach (var face in SceneDb.PartMeshDef[p]!.Faces)
                if (face.Surface == 3) ++surfaces;
        }
        Console.WriteLine($"CX grass tile {name} eligible={parts} surface3={surfaces} inline={TileBuild.Plan(model).AabbNodes}");
        if (surfaces == 0 || ModelCache.RefsOf(model) == 0)
            throw new InvalidDataException("No live installed tile with grass surfaces.");
    }

    private static TexId Draw(SessionCatalog source, ExtenderLog log, HookService hooks, SeamRegistry registry, bool reentry, DbId gui, DbId panel, DbId bar, bool leaveDuringHold = false,
        string? drive = null, Action? finishLoading = null, string art = "ls_load")
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("No device.");
        var frames = FrameRegistry.Global;
        using var window = new SecondaryWindow(640, 360);
        window.Attach(vk, hidden: true);
        DbId scene = DbScene.Create("sceneWorldNWNAnalog");
        DbId camera = default;
        var lights = new AreaLightInputs();
        var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
            .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        DbId sun = default;
        var lamp = new LampSessionCheck();
        var glow = new GlowSessionCheck();
        var vision = new VisionSessionCheck();
        FrameHoist lighting = default;
        nint world = Facade.Mint(FacadeKind.Scene, scene);
        nint view = 0;
        bool watchedStorm = false;
        var environment = new TilesetEnvironmentCheck(reentry, drive);
        TriggerAdmissionCheck? trigger = null;
        GroundClickCheck? groundClick = null;
        SpellWindowCheck? spells = null;
        var water = !leaveDuringHold && drive == null ? new WaterSessionCheck() : null;
        DbId guiCamera = default, brazier = default, shaft = default;
        nint guiView = 0;
        try
        {
            if (world == 0) throw new InvalidDataException("No live world.");
            ((delegate* unmanaged<nint, int, int, int, byte, float, void>)SceneSlots.Table[6])(
                world, 1, 1, TileBuild.EngineRing, 1, TileBuild.TileSize);
            camera = LiveArea.CreateWorldCamera(world, "camera");
            view = SceneDb.CamFacade[camera.Index];
            if (RenderSnapshot.Fold == null) throw new InvalidOperationException("Missing CX snapshot fold.");
            DbCamera.SetPosition(camera, new(5, 5, 3));
            WindowInputs.PublishSession(true);
            try { AlloyRenderer.RetireStandaloneModule(); throw new InvalidDataException("Retired an active world."); }
            catch (InvalidOperationException e) when (e.Message == "Cannot retire a live world.") { }
            try { CasterPass.RetireStandaloneModule(); throw new InvalidDataException("Retired active casters."); }
            catch (InvalidOperationException e) when (e.Message == "Cannot retire a live caster set.") { }
            PresentTarget.Ensure(640, 360);
            Grass.Style.Set(reentry ? Grass.StyleBlades : Grass.StyleTextures);
            WeatherSessionCheck.Begin(reentry);
            water?.Open();
            environment.Supply();
            if (!leaveDuringHold) trigger = TriggerAdmissionCheck.Begin(scene, gui, reentry && drive == null);
            PlaceGrassTile(scene, world);
            if (drive == null && !leaveDuringHold) groundClick = new GroundClickCheck(scene);
            PoseSessionCheck.Ground(scene, world);
            if (drive == null) LiveArea.CheckGarment(log, hooks, registry, scene, reentry);
            if (drive == null) PoseSessionCheck.Exercise(log, hooks, registry, scene, gui, world);
            GrassField.CheckGrassAdmission(scene);
            WindowInputs.PublishViewport(1, .016f);
            brazier = EmitterSessionCheck.Place(registry, scene, world);
            var model = ModelCache.Acquire("plc_x0_jar", out string? why) ?? throw new InvalidDataException(why);
            DbId placed;
            try { placed = TileBuild.PlaceStatic(scene, model, new(5, 5, 0), Quaternion.Identity); }
            finally { ModelCache.Release(model); }
            if (!SceneDb.Objects.Valid(placed) || ModelCache.RefsOf(model) == 0)
                throw new InvalidDataException("CX rejected the placed model.");
            Console.WriteLine($"CX placed {model.Name} parts={SceneDb.ObjPartCount[placed.Index]}");
            if (groundClick != null) ModelReloadCheck.Run(source, scene, world, placed, create, groundClick);
            glow.Start(log, scene, world, placed);
            SceneDb.CamFollow[camera.Index] = placed;
            if (drive == null) WindSessionCheck.Camera(camera);
            // The session publishes area-ready before the lamp batch is sealed.
            // The standalone lightmap hold governs presentation, not that send.
            WeatherSessionCheck.Acknowledge();
            LightmapBake.FinishAreaLoad(true);
            LightmapBake.AcknowledgeAreaLoad();
            Console.WriteLine($"CX area acknowledgement hold={LightmapBake.Held} " +
                $"hooked={LightmapBake.AreaHoldAvailable} seconds={Lightmap.HoldSeconds.V}");
            if (!LightmapBake.Held || !LightmapBake.AreaHoldAvailable)
                throw new InvalidDataException("CX missed the area acknowledgement.");
            EmitterSessionCheck.Scope(scene, gui);
            DayNightSessionCheck.Exercise(scene, gui);
            if (leaveDuringHold) return default;
            shaft = BeamSessionCheck.Place(scene, world);
            using var cycle = new AreaDayNight(scene);
            var header = InstalledDayNightCheck.Prepare(cycle, scene, gui, reentry);
            var lightningModels = LiveClient.InstalledWeatherModels ?? throw new InvalidDataException("No installed weather rows.");
            if (lightningModels.Length < 3 || lightningModels[1] is not ("fx_lightning01" or "plc_i05") ||
                lightningModels[2] != "fx_lightning01")
                throw new InvalidDataException("Unexpected installed storm model cells.");
            int lightPhase = 0;
            guiCamera = DbCamera.Create(FacadeParts.NewCameraObject("pnl_loadscreen"));
            guiView = Facade.Mint(FacadeKind.Camera, guiCamera);
            DbCamera.AttachToScene(guiCamera, gui);
            DbCamera.SetViewAngle(guiCamera, 0);
            DbCamera.SetOrientation(guiCamera, Quaternion.Identity);
            DbCamera.SetViewPort(guiCamera, 0, 0, 640, 360);
            DbCamera.SetPosition(guiCamera, new(-320 * TextObjects.UnitPerPixel, -180 * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[guiCamera.Index]);
            int replaced = ObjectTex.Replace(panel, "gui_replace01", art, kind: TexKind.Plain);
            if (replaced <= 0 || guiView == 0)
                throw new InvalidDataException("Missing native loading view or installed artwork.");
            var artwork = LoadingBarBinding.ArtTexture(panel, art, replaced);
            bool coverObserved = false;
            bool releasedOnFirstPresent = false, driveSent = false, driveReleased = false;
            int[] slots = new int[6];
            // A cached bake can finish before the second world view, and CX
            // checks completion before movement. Present the installed loading
            // panel first, so the held input is live on the first world view.
            if (drive != null)
            {
                WaitForCatalog();
                long before = vk.Presents, panelSubmits = vk.Submits;
                if (WindowInputs.HasWorldCommands(vk, panelSubmits))
                    throw new InvalidDataException("Loading-only view inherited work from a previous frame.");
                var barShell = Facade.ObjectShell(bar);
                ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(guiView);
                LoadingBarBinding.Request(bar, barShell, panel, art, replaced, default);
                frames.Run(FramePhase.PrePresent);
                RustHost.LoadBarState(out bool covering, out bool skip, out _);
                long queued = vk.Submits - panelSubmits;
                bool held = vk.HostFrameHeld;
                if (!covering || !skip || !LightmapBake.Held || LoadingBarBinding.PanelWait() != true ||
                    !WindowInputs.HasWorldCommands(vk, panelSubmits) || vk.ScreenNow.IsNull ||
                    DbGui.LastIssued <= 0 || !TexRegistry.Resident(artwork) ||
                    !ScreenOwner.Present(window.Handle))
                    throw new InvalidDataException($"Missing panel before {drive} covering={covering} skip={skip} held={LightmapBake.Held}.");
                frames.Run(FramePhase.PostPresent);
                LoadingBarBinding.Presented(bar, barShell);
                if (vk.Presents != before + 1 || vk.HostFrameHeld || vk.Faults != 0 ||
                    !window.Poll() || !LightmapBake.Held || LoadingBarBinding.PanelWait() != null)
                    throw new InvalidDataException($"Lost loading presentation before {drive}.");
                coverObserved = true;
                Console.WriteLine($"CX loading panel presented before {drive} with hold active, held={held} queued={queued} presents={vk.Presents - before}");
                // The movement gust belongs to the first world presentation.
                // The preceding panel is a full CX frame with its own clock.
                PoseSessionCheck.Exercise(log, hooks, registry, scene, gui, world);
                WindSessionCheck.Camera(camera);
            }
            // A new visible material may first request its textures during PrePresent.
            // Require real resident materials on the subsequent submitted view.
            int slot = RustHost.CasterSnapshot().FrameSeq;
            int baked = 0;
            int faces = 0;
            bool switched = false, verifiedGrass = false;
            int particlePhase = 0, shaftPhase = 0;
            Action? contactProbes = null;
            var thunder = new StormAudioCheck();
            bool mute = drive == "strafe";
            // A warm entry can refine the ground on the second update. Keep the
            // same exterior header as the cold bake until those tiles arrive.
            int weatherPhase = reentry ? -1 : 0;
            for (int frame = 0; frame < 360; ++frame)
            {
                water?.BeforeFrame();
                trigger?.BeforeFrame(frame);
                bool departingStrike = drive == "walk" && verifiedGrass;
                WaitForCatalog();
                Console.WriteLine("CX ready to draw: " + TexRegistry.Note());
                // Drive CX from the installed interior header for one frame under
                // the same sky policy, then return to the exterior and release it.
                AreaFogCheck.Policy(weatherPhase);
                var current = weatherPhase == 2 ? InstalledDayNightCheck.Read(1) : header;
                var step = InstalledDayNightCheck.Update(cycle, scene, current, lightPhase, out bool night);
                float projection = step.Frame.ProjectionAlpha;
                var live = DayNightBlend.FromRust(in step.Frame);
                var direction = DayNightBlend.FromRust(step.Direction);
                int tileLights = SceneDb.Lights.Live;
                Vector3 guiAmbient = SceneFeed.LightingAt(gui, default);
                if (frame == 0) InstalledDayNightCheck.CheckSunInput(lights, scene, gui, world);
                lighting = lights.Set(scene, live.Light.Ambient,
                    live.Light.Diffuse, direction, current.Words[12], night, Vector2.One, 1f, checked((byte)current.Words[15]), create);
                if (SceneDb.Lights.Live != tileLights || SceneDb.SceneAmbient[scene.Index] != live.Light.Ambient ||
                    SceneFeed.LightingAt(gui, default) != guiAmbient)
                    throw new InvalidDataException("Scene ambient or light ownership changed.");
                lighting.PlaceableLights = lamp.Count;
                if (frame == 0) DbCamera.SetClipDist(camera, .5f, 45f);
                lights.PublishFog(scene, world, ref lighting, live.Light.Fog, (int)live.Light.FogAmount, 10f, 45f);
                if (frame == 0) AreaFogCheck.RefuseForeignClear(lights, gui, world, lighting);
                int steps = LightmapBake.ObservedLightSteps;
                int seq = AlloyRenderer.FrameSeq, resolves = PostChain.ResolveSeq;
                long presents = vk.Presents, submits = vk.Submits;
                if (vk.HostFrameHeld || WindowInputs.HasWorldCommands(vk, submits))
                    throw new InvalidDataException("CX reported world work before the view.");
                ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(view);
                if (RenderSnapshot.Building.ViewCount != 1 || DbFeed.ViewCount != 1)
                    throw new InvalidDataException("Missing native view.");
                ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(guiView);
                if (RenderSnapshot.Building.ViewCount != 2 || DbFeed.ViewCount != 2 ||
                    RenderSnapshot.Building.Views[1].Scene != gui || RenderSnapshot.Building.Views[1].World)
                    throw new InvalidDataException("CX did not admit the loading view.");
                // This installed scene has a placeable and no controlled creature.
                nint barShell = Facade.ObjectShell(bar);
                if (LoadingBarBinding.PanelWait() != null)
                    throw new InvalidDataException("CX retained the preceding loading view.");
                if (frame == 0)
                {
                    try
                    {
                        LoadingBarBinding.Request(bar, barShell, panel, "gui_loadstatus", replaced, default);
                        throw new InvalidOperationException("The control's texture was accepted as the panel artwork.");
                    }
                    catch (InvalidDataException e) when (e.Message.StartsWith("Unavailable LOAD_SCREEN bitmap gui_loadstatus")) { }
                }
                LoadingBarBinding.Request(bar, barShell, panel, art, replaced, default);
                if (frame == 0)
                {
                    try
                    {
                        LoadingBarBinding.Request(bar, barShell, panel, art, replaced, default);
                        throw new InvalidDataException("CX accepted two loading requests for the same view.");
                    }
                    catch (InvalidOperationException e) when (e.Message == "Stale or duplicate CX loading view.") { }
                    try
                    {
                        LoadingBarBinding.Presented(panel, Facade.ObjectShell(panel));
                        throw new InvalidDataException("A foreign completion released the loading view.");
                    }
                    catch (InvalidOperationException e) when (e.Message == "Stale CX loading completion.") { }
                }
                bool moving = drive != null && coverObserved && !driveSent;
                if (moving && drive == "strafe") slots[5] = 1;
                GrassField.CheckStandaloneAtlases(scene);
                int stagedBefore = Beams.CheckStaged;
                int simBefore = EmitterSim.ObservedFrame;
                // First view is a non-simulating preview. Subsequent world +
                // loading view pairs must step exactly once between them.
                bool simulate = frame != 0 && particlePhase != 3;
                CasterPass.ShadowObservation.BeforeView();
                if (simulate) EmitterSim.BeginHostStep(scene, .016f);
                var snapshot = RenderSnapshot.Building;
                try
                {
                    if (frame == 0)
                    {
                        AreaFogCheck.RejectStaleAndUnwind(scene, gui, lighting, cycle);
                        try
                        {
                            using var invalid = AreaLightInputs.BindWorld(scene, in lighting, current.Words[12] ^ 1, lightningModels, thunder.Play);
                            throw new InvalidDataException("CX accepted storm facts from a different area.");
                        }
                        catch (InvalidOperationException e) when (e.Message == "Invalid CX storm area input.") { }
                    }
                    int previousBolt = Weather.StormSegGen;
                    if (weatherPhase is 1 or 3) WeatherSessionCheck.RequestFlash(bolt: weatherPhase == 3);
                    if (departingStrike && !ServerPolicy.Set("sky.flash",
                        """{"kind":"sheet","power":1,"azimuth":210,"thunder":true,"hold":true}"""))
                        throw new InvalidDataException("CX refused the departure flash.");
                    thunder.Before(weatherPhase, mute);
                    if (weatherPhase == 4 && !reentry) AreaLightInputs.ResetTexture("gui_lightning");
                    using var binding = AreaLightInputs.BindWorld(scene, in lighting, current.Words[12], lightningModels, thunder.Play);
                    cycle.RunPrePresent(scene, slots, moving && drive == "walk" ? 1 : 0);
                    AreaFogCheck.Verify(snapshot, binding.WorldFog(), camera, in lighting, weatherPhase);
                    if (weatherPhase is >= 0 and <= 3) WeatherSessionCheck.VerifyLightning(weatherPhase, reentry, previousBolt);
                    thunder.After(weatherPhase, mute);
                    if (departingStrike)
                        Console.WriteLine($"CX thunder departure sheet={Weather.StormStrikeIsSheet} sky={Weather.StormUnderSky} flash={Weather.StormFlashNow} queued={Weather.ObserveThunder().Count}");
                }
                finally
                {
                    if (simulate) EmitterSim.EndHostStep();
                    if (weatherPhase is 1 or 3 || departingStrike) WeatherSessionCheck.ReleaseFlash();
                    if (mute && weatherPhase == 4) StormAudioCheck.ReleaseMute();
                }
                CasterPass.ShadowObservation.VerifyRecorded(camera);
                if (EmitterSim.ObservedFrame != simBefore + (simulate ? 1 : 0))
                    throw new InvalidDataException("Unexpected native emitter simulation count.");
                if (LoadingDrive.Current != null) throw new InvalidDataException("CX retained a previous input frame.");
                if (moving)
                {
                    driveSent = true;
                    driveReleased = !LightmapBake.Held;
                    Console.WriteLine($"CX loading drive {drive} held={LightmapBake.Held} app={!UiHostService.LiveInternal().IsNull}");
                    slots[5] = 0;
                }
                RustHost.LoadBarState(out bool covering, out bool skip, out float output);
                if (TextRig.ViewportW != 640 || TextRig.ViewportH != 360)
                    throw new InvalidDataException("CX did not sample the loading viewport.");
                if (DbGui.LastWhy is not ('C' or 'd') || DbGui.LastIssued <= 0 || !TexRegistry.Resident(artwork))
                    throw new InvalidDataException("CX missed the installed loading art. " + DbGui.Stats());
                if (frame == 0 && art != "ls_load")
                {
                    if (!TexRegistry.TryResident(artwork, out uint texture, out var handle) || handle == 0 ||
                        !VkTextures.Resident(texture) || !vk.DescOf(VkTextures.Image((int)texture), out var image) ||
                        image.W == 0 || image.H == 0 || TexRegistry.SourceChanged(artwork, art, TexKind.Plain))
                        throw new InvalidDataException($"Missing or changed NWSync loading image {art}.");
                    TexRegistry.CheckCatalogAccess();
                }
                if (covering)
                {
                    float? statusPush = LoadingBarBinding.Delivered(bar, barShell);
                    if (!statusPush.HasValue || Math.Abs(statusPush.Value - output * 100) > .001f ||
                        LoadingBarBinding.Status(bar, barShell, 93) != statusPush)
                        throw new InvalidDataException($"CX status lost before the next GUI draw ({statusPush}/{output}).");
                    DbAnim.GetAnimation(bar, "percentage", out float at, out float duration);
                    if (duration <= 0 || !float.IsFinite(at) || Math.Abs(at * 30 - output * 100) > .001f)
                        throw new InvalidDataException($"Wrong loading sample {at}/{duration}, CX showed {output}.");
                    if (frame < 3)
                        Console.WriteLine($"CX loading bake sample verified frame={frame} shown={output} actual={at * 30}");
                }
                if (covering && skip && !coverObserved)
                {
                    var face = TextRig.Atlas ?? throw new InvalidDataException("Missing CX loading caption font.");
                    bool Hit(bool panelUp)
                    {
                        var layout = RustHost.UiHostLoadScreenLayout(TextRig.ViewportW, TextRig.ViewportH, Metrics.Scale,
                            face.LineHeight, face.Ascent, 0, panelUp, true);
                        return LoadScreen.HitSkip(TextRig.ViewportW * .5f, layout.SkipY);
                    }
                    Console.WriteLine($"CX loading art ready={TexRegistry.Resident(artwork)} issued={DbGui.LastIssued} " +
                        $"app={!UiHostService.LiveInternal().IsNull} panel={Hit(true)} backdrop={Hit(false)} " +
                        $"submits={vk.Submits - submits} held={vk.HostFrameHeld}");
                    if (!Hit(true) || Hit(false) || vk.HostFrameHeld || vk.Submits <= submits ||
                        LoadScreen.Bar() != Facade.ObjectShell(bar))
                        throw new InvalidDataException("CX did not submit the panel caption over the current control.");
                }
                if (LoadingBarBinding.PanelWait() != true)
                    throw new InvalidDataException("CX lost the installed panel before presentation.");
                coverObserved |= covering && skip && LightmapBake.Held;
                if (frame == 0) releasedOnFirstPresent = !LightmapBake.Held;
                // EndFrame clears period totals. Read the counter and submitted
                // layers together at the same point as LiveBakeInputs.
                int consumed = LightmapBake.ObservedLightSteps - steps;
                int submitted = CasterPass.ShadowObservation.BakedLightFaces;
                if (submitted != 6 * consumed || (submitted != 0 && CasterPass.VkBakeCubes.IsNull))
                    throw new InvalidDataException($"CX submitted {submitted} faces for {consumed} light steps.");
                if (submitted != 0) Console.WriteLine($"CX cube trace steps={consumed} faces={submitted}");
                var caster = RustHost.CasterSnapshot();
                Console.WriteLine($"CX shadow slot={caster.FrameSeq} bounds={CasterGatherVk.BoundsStanding} " +
                    $"views={CasterPass.LastViews} cascades={CasterPass.CascadeCount} fresh={CasterPass.CascadesFresh}");
                ++slot;
                if (frame == 0) sun = InstalledDayNightCheck.RegisteredSun(scene);
                bool blind = vision.Verify(scene, lighting.FogColour);
                if (caster.FrameSeq != slot || !FrameInputs.HasCamera || !FrameInputs.HasFocus ||
                    FrameInputs.Interior != lighting.Interior)
                    throw new InvalidDataException("CX missed the camera or shadow frame.");
                if (!blind && (!FrameInputs.HasSun || !FrameInputs.HasAreaDiffuse || !FrameInputs.HasAreaAmbient ||
                    (FrameInputs.AreaAmbient == Vector3.Zero) != (live.Light.Ambient == Vector3.Zero) ||
                    (FrameInputs.AreaDiffuse == Vector3.Zero) != (live.Light.Diffuse == Vector3.Zero) ||
                    Vector3.Distance(FrameInputs.AreaDiffuseDir, Vector3.Normalize(direction)) > 1e-5f ||
                    FrameInputs.SunDir != -FrameInputs.AreaDiffuseDir))
                    throw new InvalidDataException("CX lost the active area direction between shading and cascades.");
                if (CasterPass.CascadesFresh && CasterPass.CascadeCount > 0) baked += CasterPass.LastViews;
                var census = DrawRecipe.DiffuseCensus();
                Console.WriteLine($"CX populated view: {AlloyRenderer.HostDraws} draws, {AlloyRenderer.HostSkipped} skipped, " +
                    $"{census.resolved}/{census.named} diffuse, held={vk.HostFrameHeld}, resolves={PostChain.ResolveSeq - resolves}");
                if (AlloyRenderer.DbPassScene != scene || AlloyRenderer.HostDraws <= 0 || AlloyRenderer.HostSkipped != 0 ||
                    !WindowInputs.HasWorldCommands(vk, submits) || vk.ScreenNow.IsNull || PostChain.ResolveSeq != resolves + 1 ||
                    !ScreenOwner.Present(window.Handle) || vk.Presents != presents + 1)
                    throw new InvalidDataException($"World draw failed. {AlloyGate.CapabilityReason} {vk.LastFault}");
                if (!Beams.ProjectionDetached) throw new InvalidDataException("Projection survived a world draw.");
                int staged = Beams.CheckStaged - stagedBefore;
                frames.Run(FramePhase.PostPresent);
                environment.Observe();
                glow.Presented(frame);
                trigger?.Presented(frame);
                water?.Presented(frame);
                if (frame == 0) EmitterSessionCheck.Check(brazier);
                WindSessionCheck.Presented(frame, scene, camera);
                LoadingBarBinding.Presented(bar, barShell);
                if (LoadingBarBinding.PanelWait() != null)
                    throw new InvalidDataException("CX retained artwork past presentation.");
                if (AlloyRenderer.FrameSeq != seq + 1 || vk.HostFrameHeld || vk.Faults != 0 || !window.Poll())
                    throw new InvalidDataException($"Invalid world frame or window. {vk.LastFault}");
                if (frame != 0 && (census.named == 0 || census.resolved != census.named || census.standIn != 0))
                {
                    for (int r = 0; r < DrawRecipe.High; ++r)
                    {
                        if (DrawRecipe.Mesh(r) == null || string.IsNullOrEmpty(DrawRecipe.TexName(r, 0)) ||
                            DrawRecipe.TexHandle(r, 0) != 0) continue;
                        var owner = DrawRecipe.Model(r);
                        Console.WriteLine($"CX unresolved recipe={r} diffuse={DrawRecipe.TexName(r, 0)} " +
                            $"held={DrawRecipe.Held(r)} model={owner?.Name} refs={(owner == null ? -1 : ModelCache.RefsOf(owner))}");
                    }
                    throw new InvalidDataException("Installed diffuse textures unresolved. " + TexRegistry.Note());
                }
                faces += submitted;
                if (departingStrike) break;
                var delivered = LightmapBake.ObserveDelivery();
                if (weatherPhase < 0)
                {
                    if (delivered.Ready && !LightmapBake.Held && LightmapBake.FineTileCount() > 0)
                    {
                        Console.WriteLine($"CX exterior lightmap ready before interior check tiles={LightmapBake.FineTileCount()} landed={delivered.Landed} cached={delivered.Cached} faces={faces}");
                        weatherPhase = 0;
                    }
                    continue;
                }
                if (weatherPhase++ < 3) continue;
                if (switched)
                {
                    verifiedGrass = true;
                    break;
                }
                if (baked > 0 && delivered.Ready && !LightmapBake.Held)
                {
                    if (contactProbes == null)
                    {
                        if (particlePhase < 4 && !EmitterSessionCheck.Observe(brazier, ref particlePhase)) continue;
                        if (lightPhase < 4)
                        {
                            if (staged != 1) throw new InvalidDataException("No single shaft for projection check.");
                            Console.WriteLine($"CX sun palette phase={lightPhase} blackAmbient={FrameInputs.AreaAmbient == Vector3.Zero} cascades={CasterPass.CascadeCount}");
                            InstalledDayNightCheck.Verify(lightPhase++, projection);
                            if (drive == null && lightPhase == 1)
                                spells = new SpellWindowCheck(reentry, log, hooks);
                            continue;
                        }
                        if (reentry && !lamp.Step(source, registry, scene, world, placed)) continue;
                        if (reentry && !vision.Step(registry, scene, world)) continue;
                        // Check the identical scene before withdrawing an entire static tile.
                        // That removal changes the lightmap receiver set on the next frame.
                        if (reentry && shaftPhase == 2) VerifyLightmapDelivery();
                        if (!BeamSessionCheck.Observe(ref shaft, staged, ref shaftPhase, withdraw: reentry)) continue;
                        contactProbes = FootstepSessionCheck.Run(source, log, hooks, registry, scene, world, reentry);
                        continue;
                    }
                    FootstepSessionCheck.Presented(reentry);
                    contactProbes();
                    GrassField.CheckGrassResident(scene);
                    if (reentry)
                    {
                        verifiedGrass = true;
                        // Submit a single strike immediately before this area retires.
                        if (drive == "walk") continue;
                        break;
                    }
                    // Leave the first area on the presentation that switches from
                    // cards to blades, before the GPU classification can arrive.
                    Grass.Style.Set(Grass.StyleBlades);
                    switched = true;
                }
                if (frame > 4) Thread.Sleep(8);
            }
            environment.Presented();
            water?.Complete();
            trigger?.Complete();
            if (!verifiedGrass) throw new InvalidDataException("The grass submission check never completed.");
            if (drive != null && (!driveSent || !driveReleased || !releasedOnFirstPresent))
                throw new InvalidDataException($"CX missed the current {drive} input.");
            RustHost.LoadBarState(out bool active, out bool canSkip, out _);
            Console.WriteLine($"CX load cover observed={coverObserved} active={active} skip={canSkip} " +
                $"held={LightmapBake.Held} firstRelease={releasedOnFirstPresent}");
            // A cold device can spend CX's entire idle allowance compiling
            // before the first load-bar tick. Require the cover on re-entry.
            if ((!coverObserved && (reentry || !releasedOnFirstPresent)) || active || canSkip || LightmapBake.Held)
                throw new InvalidDataException("CX did not start and retire its loading cover.");
            if (!CasterPass.CascadesFresh || CasterPass.CascadeCount == 0 || baked == 0)
                throw new InvalidDataException("The world never baked fresh sun cascades.");
            TexRegistry.CheckCatalogAccess();
            WeatherSessionCheck.VerifyWorld(reentry, lightningModels[1]);
            if (drive == "walk")
            {
                if (Weather.ObserveThunder().Count != 1)
                    throw new InvalidDataException("Missing delayed sound on area departure.");
                Console.WriteLine("CX thunder pending on departure");
            }
            watchedStorm = !reentry;
            Console.WriteLine($"CX populated presentation verified on {window.DisplayDescription}");
            if (!reentry) VerifyLightmapDelivery();
            if (switched) GrassField.RequireGrassRead(scene);
            if (drive == null)
            {
                // The loading control hides CX's window layers until its owner
                // releases it, even after the lightmap hold has ended.
                if (spells == null || !LoadScreen.PanelUp || spells.Drawn)
                    throw new InvalidDataException("Unexpected spell window under the loading panel.");
                (finishLoading ?? throw new InvalidDataException("No loading control owner."))();
                if (LoadScreen.PanelUp) throw new InvalidDataException("The loading control remained attached.");
                void PresentSpellFrame() => PresentAndRead(null);
                void PresentAndRead(Action? read) => PresentGui(read, testLayers: true);
                void PresentDialogFrame() => PresentGui(null, testLayers: false);
                void PresentGui(Action? read, bool testLayers, bool streaming = false)
                {
                    long presented = vk.Presents;
                    if (streaming) frames.Run(FramePhase.Start);
                    else WaitForCatalog();
                    if (testLayers) FrameInputCheck.QueueGui();
                    frames.Run(FramePhase.PrePresent);
                    read?.Invoke();
                    if (!ScreenOwner.Present(window.Handle)) throw new InvalidDataException("Spell window presentation failed.");
                    frames.Run(FramePhase.PostPresent);
                    if (vk.Presents != presented + 1 || vk.HostFrameHeld || vk.Faults != 0 || !window.Poll())
                        throw new InvalidDataException("Spell window frame ownership failed. " + vk.LastFault);
                }
                for (int frame = 0; frame < 3; frame++)
                {
                    PresentSpellFrame();
                    spells.AfterPresentation(frame, registry);
                }
                spells.Verify();
                SpellChoiceCheck.Run(log, hooks, registry, reentry, PresentSpellFrame, PresentAndRead);
                QuickbarSpellCheck.Run(reentry, PresentSpellFrame);
                InventoryFrameCheck.Run(reentry, PresentSpellFrame, registry, inventory =>
                    LiveClient.CheckDialogPanel(registry, area => CX.Services.Dialog.DialogService.CheckEscapeOrder(
                        log, hooks, inventory, PresentDialogFrame, area)));
                LiveClient.CheckDialogPanel(registry, area =>
                    CX.Services.Dialog.DialogService.CheckWindow(log, hooks, reentry, PresentDialogFrame, area));
                InteractFeedbackCheck.Lifetime(PresentDialogFrame);
                // Complete the placement's follow lifetime before the server player takes the camera.
                // These are full scene ticks. Run after the wind and frame-count checks.
                LiveArea.CheckWorldFollow(camera, scene, placed);
                var targetKeys = TargetFrameCheck.CheckArea(camera, scene, log, PresentDialogFrame);
                // The locked creature frame consumes names before the chat window opens.
                using var language = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
                WindowInputs.SetCodepage(language.RootElement.GetProperty("single").Deserialize<int[]>()!);
                try { MouseAimCheck.Run(camera, scene, PresentDialogFrame, hooks, targetKeys, reentry, log, registry); }
                finally { WindowInputs.ReleaseLanguage(); }
                MouseFeedbackCheck.Run();
                GearSessionCheck.Options(PresentDialogFrame);
                LiveClient.CheckDialogPanel(registry, area => ChatWindowCheck.Run(log, hooks, PresentDialogFrame, area, camera, scene));
                LiveClient.CheckReadout(log, reentry, PresentDialogFrame);
                LiveArea.CheckStreaming(log, reentry, () => PresentGui(null, testLayers: false, streaming: true));
                SpellCatalogCheck.Run(reentry);
                bool playerDetail = false;
                ModelDef? subject = null;
                PoseSessionCheck.WithPlayer(log, hooks, registry, scene, player =>
                {
                    subject = SceneDb.ObjModel[player.Index];
                    LiveArea.CheckCameraMode(camera, scene, player, placed, PresentDialogFrame, reentry, log, hooks);
                    playerDetail = CharacterLodCheck.Run(camera, player, placed, PresentEquipment);
                });
                // Presenting the panel admits the subject's draw recipes. Exercise
                // native eviction of just that idle model before the next area.
                if (subject == null || !ModelCache.Idle(subject) || !ModelCache.Invalidate(subject.Name) ||
                    ModelCache.Holds(subject))
                    throw new InvalidDataException("Photo subject did not retire after its last camera.");
                for (int r = 0; r < DrawRecipe.High; ++r)
                    if (ReferenceEquals(subject, DrawRecipe.Model(r)))
                        throw new InvalidDataException("Photo subject retained a recipe after eviction.");
                Console.WriteLine("CX photo subject idle=true evicted=true recipes=retired");
                LiveArea.CheckApproach(registry, scene, camera, PresentEquipment);
                if (!playerDetail) throw new InvalidDataException("Character detail did not follow the controlled model.");

                void PresentEquipment()
                {
                    WaitForCatalog();
                    long before = vk.Presents;
                    ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(view);
                    frames.Run(FramePhase.PrePresent);
                    if (!ScreenOwner.Present(window.Handle)) throw new InvalidDataException("Equipment presentation failed.");
                    frames.Run(FramePhase.PostPresent);
                    if (vk.Presents != before + 1 || vk.HostFrameHeld || vk.Faults != 0 || !window.Poll())
                        throw new InvalidDataException("Equipment presentation ownership failed. " + vk.LastFault);
                }
            }
            if (drive == "strafe")
            {
                // Present only the existing loading camera between two installed
                // worlds. No host writes to the published view or fog state.
                if (!FrameInputs.FogOn || !FrameInputs.HasAreaFogAmount)
                    throw new InvalidDataException("No active area fog before loading view.");
                WaitForCatalog();
                var standalone = RenderSnapshot.Building;
                ((delegate* unmanaged<nint, void>)CameraSlots.Table[3])(guiView);
                long presented = vk.Presents;
                frames.Run(FramePhase.PrePresent);
                if (standalone.ViewCount != 1 || standalone.Views[0].Scene != gui || standalone.Views[0].World ||
                    standalone.Hoist.HaveArea || standalone.Views[0].Fog.On || FrameInputs.FogOn ||
                    FrameInputs.HasAreaFogAmount || FrameInputs.FogAmount != 0)
                    throw new InvalidDataException("CX did not replace the last world fog on the loading camera.");
                if (!ScreenOwner.Present(window.Handle)) throw new InvalidDataException("Failed loading camera presentation.");
                frames.Run(FramePhase.PostPresent);
                if (vk.Presents != presented + 1 || vk.HostFrameHeld || vk.Faults != 0 || !window.Poll())
                    throw new InvalidDataException("CX failed to release the loading view.");
                Console.WriteLine("CX loading camera replaced area fog before the next world");
            }
            // Exercise the standalone GUI after both cached movement visits.
            // A preview's own frame walk and readback must not sit between them.
            if (drive == "walk")
            {
                PreviewViewportCheck.Run(log, hooks, registry, window, source, scene, finishLoading ?? throw new InvalidDataException("Missing panel owner."));
                if (Weather.ObserveThunder().Count != 1)
                    throw new InvalidDataException("GUI preview consumed a pending world event.");
            }

            void VerifyLightmapDelivery()
            {
                Console.WriteLine($"CX area lighting match={FrameInputs.AreaPtr == (nint)scene.Value} enabled={LightmapBake.Enabled} " +
                    $"chart={MeshChart.Armed}/{MeshChart.Offered} empty={LightmapBake.NoStaticLights} {LightmapBake.Describe()}");
                var delivery = LightmapBake.ObserveDelivery();
                int receivers = 0;
                for (int i = 0; i < AlloyRenderer._oDbPart.Length; ++i)
                    if (AlloyRenderer.DbSlot(i) && LightmapBake.HasRecordForSelfCheck(i)) ++receivers;
                Console.WriteLine($"CX lightmap reentry={reentry} faces={faces} pages={LightmapBake.VkLivePages} " +
                    $"landed={delivery.Landed} cached={delivery.Cached} receivers={receivers} ready={delivery.Ready}");
                if (FrameInputs.AreaPtr != (nint)scene.Value || !LightmapBake.Enabled || LightmapBake.Held ||
                    LightmapBake.SetHash == 0 || LightmapBake.VkLivePages == 0 || !delivery.Ready ||
                    receivers == 0 || delivery.Landed < receivers ||
                    (reentry ? faces != 0 || delivery.Cached != delivery.Landed : faces == 0 || delivery.Cached != 0))
                    throw new InvalidDataException("Incomplete CX lightmap delivery.");
            }
            return artwork;
        }
        finally
        {
            glow.End();
            water?.Dispose();
            spells?.Dispose();
            vision.Dispose();
            lamp.Dispose();
            AreaFogCheck.Release();
            EmitterSessionCheck.Release(brazier);
            if (!shaft.IsNull) ObjectSlots.DestroyRecord(shaft);
            WeatherSessionCheck.End();
            if (Weather.ObserveThunder().Count != 0)
                throw new InvalidDataException("CX thunder survived area release.");
            if (watchedStorm)
            {
                if (!TexRegistry.Forget("gui_lightning"))
                    throw new InvalidDataException("A CX lightning watch survived the catalog.");
                Console.WriteLine("CX storm panel released before catalog retirement");
            }
            WindSessionCheck.Release(scene);
            GrassField.CheckGrassDeparture(scene);
            if (guiView != 0) Facade.Retire(guiView);
            if (SceneDb.Cameras.Valid(guiCamera)) DbCamera.Destroy(guiCamera);
            if (SceneDb.Cameras.Valid(camera))
            {
                SceneDb.CamFollow[camera.Index] = default;
                WorldShaderInputs.UnbindWorldInputs(camera);
                LiveArea.DestroyCheckCamera(camera);
            }
            lights.Dispose();
            InstalledDayNightCheck.VerifySunRelease(sun);
            if (!sun.IsNull)
            {
                AreaFogCheck.VerifyClear(Vector3.Zero);
                Console.WriteLine("CX area clear released to black on retirement");
            }
            LiveClient.RetireUntiledPlacements(scene);
            if (SceneDb.Tiles.Live != 0) throw new InvalidDataException("Grass terrain survived scene retirement.");
            if (world != 0) Facade.Retire(world);
            try
            {
                groundClick?.WithoutTile();
                trigger?.BeforeRevoke();
            }
            finally { DbScene.Destroy(scene); }
            environment.Release(leaveDuringHold);
            groundClick?.Released();
            trigger?.Released();
            if (!sun.IsNull) InstalledDayNightCheck.RejectNonWorld(lights, scene);
            GrassField.RequireNoGrassResult();
        }
    }
}
