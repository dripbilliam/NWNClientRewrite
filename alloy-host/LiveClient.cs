using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

// Called on the game's main thread. Only the client's own lifecycle and raw
// game data cross the ABI. The live renderer and its SceneDb stay in process.
public static unsafe partial class LiveClient
{
    private static int _owner;
    private static nint _ui;
    private static string _error = "";
    private static StreamWriter? _file;
    private static ExtenderLog? _log;
    private static SessionCatalog? _resources;
    private static ModelLifetimeCheck? _modelCheck;
    private static object? _modelRetirement;
    private static LiveArea? _area;
    private static PlayerItemIcons? _areaIcons;
    internal static LiveArea? FrameArea => _area;
    private static VkBackend? _vk;
    private static SecondaryWindow? _window;
    private static MenuSettingsCheck? _menuSettingsCheck;
    private static LiveTiming? _timing;
    internal static FrameDropLog? FrameDrops { get; private set; }
    private static int _frames, _retired;
    private static long _areaStart;
    private static double _pendingDelta, _textureWorkMs;

    private static int Fail(Exception error)
    {
        _error = error.ToString();
        try { _file?.WriteLine(_error); } catch { }
        return 1;
    }

    private static void RequireOwner()
    {
        if (_owner != Environment.CurrentManagedThreadId || _vk == null)
            throw new InvalidOperationException("Alloy is not running on its owner thread.");
    }

    private static string Text(byte* value) => Marshal.PtrToStringUTF8((nint)value)
        ?? throw new ArgumentNullException(nameof(value));

    private static int Write(byte* dst, int capacity, string text)
    {
        if (dst == null || capacity <= 0) return 0;
        var buffer = new Span<byte>(dst, capacity);
        Encoding.UTF8.GetEncoder().Convert(text.AsSpan(), buffer[..^1], true, out _, out int count, out bool complete);
        buffer[count] = 0;
        // Readers must retry a short buffer. A truncated spell ledger is invalid JSON.
        return complete ? count : Encoding.UTF8.GetByteCount(text);
    }

    [UnmanagedCallersOnly]
    public static int LastError(byte* dst, int capacity) => Write(dst, capacity, _error);

    // Walk telemetry needs only the controlled joints. Reserve full scene
    // residency and shadow accounting for the phase boundaries.
    [UnmanagedCallersOnly]
    public static int PlayerSample(byte* dst, int capacity)
    {
        try
        {
            RequireOwner();
            var pose = _area?.ControlledPose(_frames) ?? throw new InvalidOperationException("No Alloy player.");
            return Write(dst, capacity, System.Text.Json.JsonSerializer.Serialize(pose));
        }
        catch (Exception error) { Fail(error); return 0; }
    }

    // Observing a catalog after retirement must never issue a new acquisition.
    private static object WaterNoiseStats()
    {
        var (asked, id) = FrameSnapshot.StandaloneNoise;
        uint image = 0;
        bool resident = !id.IsNull && TexRegistry.TryResident(id, out image, out _) && VkTextures.Resident(image);
        return new
        {
            asked, id = id.Value, name = id.IsNull ? "" : TexRegistry.ResrefOf(id), image, resident,
            failed = asked && TexRegistry.Final(id),
#if NWNANALOG_STANDALONE
            shinyBound = PartTable.BumpyWaterResolved,
#endif
            shiny = PartTable.BumpyWaterOn,
            draws = AlloyRenderer.Counters._drawsByClass[(int)AlloyClass.Water]
        };
    }

    [UnmanagedCallersOnly]
    public static int Stats(byte* dst, int capacity)
    {
        try
        {
            var area = _area;
            var textures = TexRegistry.CountOwners();
            int width = _vk == null ? 0 : PresentTarget.Width;
            int height = _vk == null ? 0 : PresentTarget.Height;
#if NWNANALOG_STANDALONE
            var window = _vk?.ReadWindowFacts() ?? default;
            var nameplateIds = _observePlates ? CX.Services.Nameplate.NameplateService.StandaloneIds() : null;
#endif
            return Write(dst, capacity, System.Text.Json.JsonSerializer.Serialize(new
            {
                generation = area?.Generation ?? -1, tiles = area?.Count ?? 0, frames = _frames,
                placementTexture = area?.TracedPlacementTexture(), environmentMap = AlloyEnvMap.Describe(), waterNoise = WaterNoiseStats(), device = DeviceReceipt(), nui = NuiReceipt(),
                streamingBar = area?.StreamingBarEvidence, pointer = _pointer?.Evidence(),
                catalog = _resources?.Stats, modelRetirement = _modelRetirement, streaming = TexRegistry.StreamingStats, textureWorkMs = _textureWorkMs,
                presents = (_vk?.Presents ?? 0) - _areaStart - (_loadingOnly - _loadingAtAreaStart), retired = _retired,
                loading = _loading?.Stats, loadingOwner = _loadingOwner, loadingEpoch = _loadingEpoch,
                recordingNotice = CX.Ui.LoadScreen.PanelUp || MovieService.OnScreen ? null : _recordingNotice?.Vertices,
                loadingRetired = _loadingRetired, loadingOnly = _loadingOnly, loadingShown = _loadingShown,
                loadingPanelUp = CX.Ui.LoadScreen.PanelUp,
                loadingLastOwner = _loadingLastOwner, loadingLastEpoch = _loadingLastEpoch,
                surfaceVisible = _window?.Visible ?? false, surfaceAligned = _window?.Aligned ?? false,
                surfaceHides = _window?.HideCount ?? 0,
                debugSelector = _debug == null ? null : new
                {
                    active = _debug.Active, view = _debug.View,
                    menuBound = _debugMenu != null && CX.Alloy.NuiFlush.OwnsStandalone(_debugMenu.Live.Context),
                    serverBound = _nui != null && CX.Alloy.NuiFlush.OwnsStandalone(_nui.Owner.Live.Context),
                    frames = CX.Alloy.NuiFlush.StandaloneFrames, commands = CX.Alloy.NuiFlush.StandaloneCommands,
                    queued = (long)(_debugMenu?.Queued ?? 0)
                },
                localWindow = _config == null ? null : new
                {
                    view = _config.Window.View, tools = _config.Window.ClientTools,
                    bound = CX.Alloy.NuiFlush.OwnsStandalone(_config.Context),
                    commands = CX.Alloy.NuiFlush.StandaloneCommands
                },
                draws = AlloyRenderer.HostDraws, skipped = AlloyRenderer.HostSkipped, faults = _vk?.Faults ?? 0,
                loginProfiles = _loginPanel?.Stats, loginRetired = _loginRetired,
                levelPanel = _levelPanel?.Stats, levelRetired = _levelRetired, levelShown = _levelShown && _levelNotice == null,
                levelNotice = _levelNotice?.Stats, levelNoticeRetired = _levelNoticeRetired, levelNoticeShown = _levelShown && _levelNotice != null,
                preBrowser = _preBrowser?.Stats, preBrowserRetired = _preBrowserRetired,
                preNotice = _preNotice?.Stats, preNoticeRetired = _preNoticeRetired,
                movie = MovieStats, startupStatus = _startupStatus?.Receipt, startupSplash = _startupSplash?.Stats, preMain = _preMain?.Stats, mainGate = GameGate.AtMainMenu, inModule = GameGate.InModule,
                preMainRetired = _preMainRetired, preMainGrab = _preMain != null && CX.Ui.UiHost.HasPointerGrab,
                preMainGear = _preMain == null ? null : SpellbookCheck.OptionsGear(),
                preMainSettings = _preMain == null ? null : SpellbookCheck.SettingsPanel(),
                preMainSkin = _menuSettingsCheck?.Stats,
                desktopNotices = area?.DesktopNoticeStats,
                partyPanel = area?.PartyStats, compass = area?.CompassStats, quickbar = area?.QuickbarStats, actionQueue = area?.ActionQueueStats,
                effectBar = area?.EffectBarStats, characterSheet = area?.CharacterSheetStats, journal = area?.JournalStats, players = area?.PvpStats, optionsPanel = area?.OptionsStats, keysPanel = area?.KeysStats, videoPanel = area?.VideoStats, optionsTooltip = area?.OptionsTooltipStats,
                invitation = area?.InviteStats, store = area?.StoreStats, barter = area?.BarterStats, examine = area?.ExamineStats, editPopup = area?.EditPopupStats, dmCreator = area?.DmCreatorStats, dmChooser = area?.DmChooserStats,
                cxBar = area?.CustomBar?.Stats(), chat = _chat?.Stats(), spells = _spells?.Stats(), interact = InteractStats(), interactSession = _interact != null,
                conversation = ConversationStats(),
                combatTextActive = CX.Services.CombatText.CombatTextService.StandaloneActive,
                combatText = _observeCombat ? CX.Services.CombatText.CombatTextService.StandaloneStats() : null,
#if NWNANALOG_STANDALONE
                nameplates = nameplateIds == null ? null : CX.Services.Nameplate.NameplateService.StandaloneStats(nameplateIds.Length),
                nameplateIds, nameplateBands = _observePlates ? CX.Services.Nameplate.BandWords.Current : null,
#else
                nameplates = _observePlates ? CX.Services.Nameplate.NameplateService.StandaloneStats() : null,
                nameplateIds = _observePlates ? CX.Services.Nameplate.NameplateService.StandaloneIds() : null,
#endif
                nameplatesActive = _plates != null || CX.Services.Nameplate.NameplateService.StandaloneActive,
                effectModels = area?.EffectCount ?? 0, effectVisible = area?.VisibleEffectCount ?? 0, effectListeners = area?.EffectListenerCount ?? 0,
                effectCurves = area?.EffectCurveCount ?? 0, inventory = area?.InventoryStats(),
                mapPanel = area?.MapStats, mapNote = area?.NoteStats, modelReload = area?.ModelReload,
                weather = _ui == 0 || (_modelCheck != null && _timing == null) ? area?.WeatherStats : null,
                skyAlpha = area?.SkyAlphaStats(_ui == 0),
                retainedShells = _ui == 0 ? new
                {
                    held = CX.Alloy.Seam.SeamShell.Held, unmarked = CX.Alloy.Seam.SeamShell.Unmarked,
                    parts = CX.Alloy.Seam.PartShell.Held
                } : null,
                skyView = _ui == 0 && _vk != null ? SkyView.Stats() : null,
                keyholeCheck = area?.KeyholeCheck,
                skyFit = !CasterPass.SkyMapFit.IsNone, skyFresh = CasterPass.SkyFresh,
                coverFit = CasterPass.CoverVp != default, coverFresh = CasterPass.CoverFresh,
                coverRead = CasterPass.ShadowObservation.HasCoverRead,
                coverPending = CasterPass.ShadowObservation.CoverPending,
                transitionCount = DbTriggers.Count,
                transitionSource = area != null && (_ui == 0 || (_modelCheck != null && _timing == null)) ? new
                {
                    scene = area.Scene.Value, facade = SceneDb.SceneFacade[area.Scene.Index] != 0,
                    create = CX.Engine.EngineFn.AurPartTriggerCreate != null,
                    delete = CX.Engine.EngineFn.AurPartTriggerDelete != null,
                    release = CX.Engine.EngineFn.AurPartTriggerReleaseMemory != null,
                    highlightSetter = CX.Engine.EngineFn.AurPartTriggerSetHighlight != null,
                    paramsSetter = CX.Engine.EngineFn.AurPartTriggerSetHighlightParams != null,
                    enrolled = CX.Alloy.TriggerHighlight.Enrolled, drawn = CX.Alloy.TriggerHighlight.Drawn,
                    entries = Enumerable.Range(0, DbTriggers.Count).Select(DbTriggers.At)
                        .Select(t => new
                        {
                            scene = t.Scene.Value, outline = t.Outline.Length, triangles = t.Tris.Length / 3,
                            minX = t.Min.X, minY = t.Min.Y, minZ = t.Min.Z,
                            maxX = t.Max.X, maxY = t.Max.Y, maxZ = t.Max.Z,
                            id = t.Payload, active = t.Highlighted, half = t.Half, height = t.Height,
                            r = t.Colour.X, g = t.Colour.Y, b = t.Colour.Z, alpha = t.Colour.W
                        }).ToArray()
                } : null,
                props = area?.PropCount ?? 0, propParts = area?.ResidentPropParts() ?? 0,
                actors = area?.ActorCount ?? 0, pieces = area?.ActorPieces ?? 0, actorParts = area?.ActorParts ?? 0,
                items = area?.ItemCount ?? 0, itemPieces = area?.ItemPieces ?? 0,
                controlledPaletteRows = area?.ControlledPaletteRows(), playbackCheck = area?.PlaybackSample,
                poseOwners = area?.PoseOwners ?? 0, poseArmed = RustHost.AnimPoseArmed(),
                plt = textures.Plts, actorMoves = area?.ActorMoves ?? 0,
                lookRequests = area?.LookRequests ?? 0, lookingActors = area?.LookingActors ?? 0,
                actorEventOwners = area?.ActorEventOwners ?? 0, actorEventDeliveries = area?.ActorEventDeliveries ?? 0,
                cxCallbacks = CX.Alloy.Seam.CallbackList.Alive,
                piecePlays = area?.PiecePlays ?? 0, playingActors = area?.PlayingActors ?? 0, controlled = area?.ControlledPose(_frames),
                wind = new { owned = AlloyWind.Owned, scene = AlloyWind.StandaloneScene.Value,
                    x = AlloyWind.Base.X, y = AlloyWind.Base.Y, z = AlloyWind.Base.Z, status = AlloyWind.Describe() },
                grass = GrassField.HostStats(), worldCamera = area?.Camera.Value ?? 0, targetPreview = WorldShaderInputs.TargetStats, lighting = area?.LightStats(), particles = EmitterSim.HostStats, worldScene = area?.Scene.Value ?? 0, glow = GlowStats(),
                bake = new { pages = LightmapBake.VkLivePages, hasSet = LightmapBake.SetHash != 0, cubes = !CasterPass.VkBakeCubes.IsNull,
                    refused = LightmapBake.LoadRefusals, loaded = area?.AreaAcknowledged == true },
                placeableLights = area?.Lamps ?? 0, shadows = CasterPass.ShadowObservation.Stats(_timing != null),
                timing = _timing?.Snapshot(),
                gpuPassMs = _timing?.PassTotals,
                lights = area == null ? 0 : FrameInputs.LightCount,
                localLights = area == null ? 0 : FrameInputs.LocalLightCount,
                localOwners = _ui != 0 && _modelCheck != null ? area?.LocalLightOwners() : null,
                shadowLights = area == null ? 0 : FrameInputs.LightsWithCube,
                screenW = CX.Alloy.Seam.SeamFrame.ScreenW, screenH = CX.Alloy.Seam.SeamFrame.ScreenH,
                guiScale = CX.Alloy.Seam.SeamFrame.GuiScale,
                renderWidth = AlloyRenderer.RenderWidth, renderHeight = AlloyRenderer.RenderHeight,
                // The world target is sized by CX. The screen and swapchain stay at display size.
                targetRenderWidth = width > 0 ? PostChain.RenderSize(width) : 0,
                targetRenderHeight = height > 0 ? PostChain.RenderSize(height) : 0,
#if NWNANALOG_STANDALONE
                swapWidth = window.Width, swapHeight = window.Height,
#else
                swapWidth = _vk?.HostSwapWidth ?? 0, swapHeight = _vk?.HostSwapHeight ?? 0,
#endif
                textures = textures.Textures, textureReferences = textures.References, width, height
            }));
        }
        catch (Exception error) { Fail(error); return 0; }
    }

    [UnmanagedCallersOnly]
    public static int StartWindow(long hwnd, int shadowLights) => StartRenderer(hwnd, false, shadowLights);

    // CX reads these restart settings once when it declares the shadow group.
    // An explicit launch override counts active lights. Give CX four additional
    // slots for lights leaving the set, under its own fade policy.
    private static void ConfigureShadows(int active)
    {
        const int reserve = 4;
        if ((uint)active > CasterPass.MaxCubes - reserve)
            throw new ArgumentOutOfRangeException(nameof(active));
        int cubes = active == 0 ? 0 : active + reserve;
        Settings.Read($"shadow.cubes={cubes}\nshadow.fadeslots={reserve}\n");
        if (Shadows.Cubes.Boot != cubes || Shadows.FadeSlots.V != reserve)
            throw new InvalidOperationException("Alloy refused the startup point shadow budget.");
    }

    private static int StartRenderer(long hwnd, bool offscreenCheck, int shadowLights, string? checkProfile = null)
    {
        bool claimed = false;
        try
        {
            if (_owner != 0 || (hwnd == 0) != offscreenCheck) throw new InvalidOperationException("Invalid Alloy startup or window.");
            _owner = Environment.CurrentManagedThreadId;
            claimed = true;
            _ui = (nint)hwnd;
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            string? profile = offscreenCheck ? checkProfile : Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_PROFILE");
            _menuSettingsCheck = offscreenCheck ? null : MenuSettingsCheck.Start(profile);
            var logs = Program.ConfigureDirectories(offscreenCheck &&
                Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_COLD_BAKE_CHECK") == "1", profile);
            _file = new StreamWriter(Path.Combine(logs, $"live-{Environment.ProcessId}.log"), false)
                { AutoFlush = true };
            // CX emits periodic Vulkan measurements even without a profiler.
            // Keep diagnostics, but do not record samples in functional runs.
            var file = _file;
            bool functional = Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1";
            _log = new ExtenderLog { Tap = message =>
            {
                if (functional && Program.FrameMeasurement(message)) return;
                FrameDrops?.Observe(message, _frames + 1);
                file.WriteLine(message);
            } };
#if NWNANALOG_STANDALONE
            RustHost.Attach(_log);
#endif
            if (profile != null)
            {
                Settings.Load(_log);
                KnobGroup.Log = _log;
            }
            FrameDropLog.Register();
            WorkTraceSettings.Register(logs, offscreenCheck ? checkProfile != null : !functional);
            if (!offscreenCheck && !functional) FrameDrops = new FrameDropLog(logs);
            // A normal window inherits both shadow settings from the CX profile.
            if (offscreenCheck || shadowLights != -1) ConfigureShadows(shadowLights);
#if NWNANALOG_STANDALONE
            // CX binds the resource chain and shader sizes after the startup knobs settle.
            ShaderResource.Attach();
#endif
            RegisterLightConsumption(FrameRegistry.Global);
            RegisterObjectFactory(FrameRegistry.Global, _log);
            HitTest.Log = _log;
            HitFeed.Logger(_log);
#if !NWNANALOG_STANDALONE
            CX.Services.Camera.CameraService.RegisterStandalone(_log);
            if (_ui != 0)
            {
                CX.Services.Camera.MouseLookService.RegisterStandaloneAim(_log);
                CX.Services.Camera.TabTargetService.RegisterStandalone(_log);
                CX.Services.Camera.FreeCameraService.RegisterStandalone(_log);
            }
#endif
            _vk = AlloyRenderer.StartHost(_log);
            if (RenderSnapshot.Fold == null) throw new InvalidOperationException("Missing CX snapshot fold.");
#if !NWNANALOG_STANDALONE
            Weather.InstallStandalone(_log);
            // Only the retained v0.16.5 build publishes area values at this event.
            RenderSnapshot.Fold += static frame =>
            {
                // A GUI-only loading presentation can precede any area light
                // inputs. The world camera is always first when requested.
                if (frame.ViewCount > 0 && frame.Views[0].World) _area?.FoldLighting(frame);
            };
#endif
            // Pixel fixtures need 1:1 output. Real windows use the CX render scale.
            if (offscreenCheck) Post.Scale.V = 1f;
            // Main-menu edits are real user choices, including before login.
            // End CX's startup write hold once the renderer has started.
            if (profile != null) KnobFile.BootEnded(_log);
            return 0;
        }
        catch (Exception error)
        {
            int result = Fail(error);
            // The caller owns shutdown only after start succeeds. A duplicate
            // start must leave the existing client and its device alone.
            if (claimed)
            {
                try { CloseRenderer(); }
                catch (Exception cleanup) { return Fail(new AggregateException(error, cleanup)); }
            }
            return result;
        }
    }

    private static void AttachCatalog(SessionCatalog catalog)
    {
#if NWNANALOG_STANDALONE
        catalog.StoreLog = _log;
#endif
        TexRegistry.SessionSource = catalog;
        // Travel can replace the catalog between two in-module frame latches.
        // Give CX the same refresh event the original resource manager sends.
        TextFontBake.RequestRefresh();
        AttachMaterialFeed(_log!);
        catalog.InstallModels();
        CX.Alloy.Seam.ObjectFns.ResourcePresent = catalog.HasModel;
    }

    [UnmanagedCallersOnly]
    public static int OpenAreaWithCatalogNames(int generation, int width, int height, double transition,
                               int profile, delegate* unmanaged<byte*, int, byte**, int> read, delegate* unmanaged<byte*, int, int> kind,
                               delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
                               delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file,
                               delegate* unmanaged<int, nint, delegate* unmanaged<nint, byte*, int, int>, int> names)
    {
        bool claimed = false;
        try
        {
            RequireOwner();
            if (_area != null || _resources != null) throw new InvalidOperationException("Retire the previous Alloy area before opening another.");
            if (profile is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(profile));
            _modelCheck = profile == 1 || _ui == 0 || Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1"
                ? new ModelLifetimeCheck() : null;
            var catalog = new SessionCatalog(read, kind, locate, file, names)
            {
                ObserveParsedModel = _modelCheck == null ? null : _modelCheck.Observe
            };
            _resources = catalog;
            claimed = true;
            Weather.ResetArea(awaitingPlacement: true);
            LightmapBake.BeginAreaLoad();
            AttachCatalog(catalog);
            InstalledPalettes.Load();
#if NWNANALOG_STANDALONE
            WindowInputs.RequireAreaGui(_vk!);
#else
            // Cold area entry may request a shader notice before a menu or
            // world frame. Use the bound catalog and the actual CX device.
            int beforeGui = AlloyRenderer.FrameSeq;
            if (!GuiPassVk.PrepareStandalone(_vk!, _log!) || _vk!.Faults != 0 ||
                _vk.HostFrameHeld || AlloyRenderer.FrameSeq != beforeGui)
                throw new InvalidOperationException("CX GUI startup failed before world admission.");
#endif
            _file!.WriteLine(PltPalettes.Note());
            CasterPass.ShadowObservation.BeginArea();
            _areaStart = _vk!.Presents;
            _loadingAtAreaStart = _loadingOnly;
            _frames = 0;
            _pendingDelta = _textureWorkMs = 0;
            var timing = profile == 1 ? new LiveTiming(_vk) : null;
            WorkTraceSettings.Tick(generation);
            _area = new LiveArea(catalog, generation, width, height, transition);
            _area.StartPoses(_log!);
#if NWNANALOG_STANDALONE
            WindowInputs.PublishArea(_area);
#else
            GameGate.InModule = true;
#endif
            if (_ui != 0)
            {
                if (CX.Ui.KnobPanelService.StandaloneWindow == null || _areaIcons != null)
                    throw new InvalidOperationException("Invalid CX settings window or catalog lifetime.");
                // The server HUD can show held images, menus and cards before an
                // inventory opens. Keep its item catalog until ReleaseArea returns.
                _areaIcons = new PlayerItemIcons(_area);
            }
            GrassField.HostBegin(_area.Scene);
            AttachGlow(_area);
            WindowInputs.BindWind(_log!, _area.Scene);
            FrameSnapshot.OwnNoise();
            _timing = timing;
            _file!.WriteLine($"Area generation {generation}, {width}x{height} tiles.");
            return 0;
        }
        catch (Exception error)
        {
            // A failed open does not transfer the catalog to the caller.
            // Drop our claim before the extension releases its callbacks.
            if (claimed)
            {
                try { ReleaseArea(); }
                catch (Exception cleanup) { return Fail(new AggregateException(error, cleanup)); }
            }
            return Fail(error);
        }
    }

    [UnmanagedCallersOnly]
    public static int PlaceTileWithLoops(int generation, int index, byte* resref, int elevation, int orientation,
                                           double r1, double g1, double b1, double r2, double g2, double b2,
                                           byte* replacement, int loop1, int loop2, int loop3)
    {
        try
        {
            RequireOwner();
            if (_area == null || generation != _area.Generation)
                throw new InvalidOperationException("Tile belongs to a different area.");
            _area.Tile(index, Text(resref), elevation, orientation,
                new((float)r1, (float)g1, (float)b1), new((float)r2, (float)g2, (float)b2), Text(replacement), loop1, loop2, loop3);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CameraWithCut(int generation, double x, double y, double z, double w,
                                    double qx, double qy, double qz, double fovy, int cut)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation)
                throw new InvalidOperationException("Camera belongs to a different area.");
            if (cut is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(cut));
            _area.SetCamera(new((float)x, (float)y, (float)z), new((float)qx, (float)qy, (float)qz, (float)w), (float)fovy);
            // Only an accepted pose can invalidate the current world's history.
            if (cut == 1) AlloyRenderer.CameraCut();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int HideWorld(int generation)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _area?.Generation != generation)
                throw new InvalidOperationException("No game window for the current area.");
            if (_window?.Visible == true)
            {
#if NWNANALOG_STANDALONE
                if (_spells?.Installed == true) CX.Services.Spellbook.SpellbookService.ClearWindowKeys();
#else
                CX.Services.Inventory.InventoryService.StandalonePointerLost();
#endif
                CX.Ui.UiInputService.OnWindowEvent(CX.Ui.UiInputService.SdlWindowHidden);
            }
            FrameDrops?.Reset();
            _area.CameraPresented = false;
            _loadingShown = false;
            _levelShown = false;
            _window?.Hide();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int DrawWithDrive(int generation, int width, int height,
                           double delta, long controlled, int nowMs, double windX, double windY, double windZ, double guiScale,
                           int optionsActive, int optionsShown, int* driveKeys, int driveCount, int driveWalk)
    {
        LiveTiming? timing = null;
        try
        {
            RequireOwner();
            var area = _area;
            _levelShown = false;
            if (_ui == 0) throw new InvalidOperationException("World presentation requires the game window.");
            if (!float.IsFinite((float)guiScale) || (float)guiScale <= 0)
                throw new ArgumentOutOfRangeException(nameof(guiScale));
            if (area == null || area.Generation != generation || !area.Ready) throw new InvalidOperationException("The current area is stale or incomplete.");
            if (!double.IsFinite(delta) || delta < 0) throw new ArgumentOutOfRangeException(nameof(delta));
            var vk = _vk!;
            var drops = FrameDrops?.Begin(generation, _frames + 1,
                _loading == null && optionsActive == 0 && GameGate.InWorld);
            AttachSurface(vk, width, height);
            if (!_window!.TryPlaceBelow(ref width, ref height, false))
            {
                drops?.Reset();
                if (_frames > 0) _pendingDelta += delta;
                return 3;
            }
            long start = _timing == null ? 0 : System.Diagnostics.Stopwatch.GetTimestamp();
            drops?.Textures();
            area.OptionsActive = InputBit(optionsActive);
            area.OptionsShown = InputBit(optionsShown);
            if (area.OptionsShown && !area.OptionsActive) throw new InvalidDataException("Options panel outside its menu.");
#if NWNANALOG_STANDALONE
            WindowInputs.PublishArea(area);
#endif
            area.CustomBar?.Publish();
#if !NWNANALOG_STANDALONE
            _nui?.Update(_resources!);
#endif
            // The first uncovered view establishes this area's HUD.
            var streaming = _loading == null && GameGate.InGame && area.WorldShown ? area : null;
            bool ready = TexRegistry.PrepareTextureFrame(streaming);
            if (_timing != null) _textureWorkMs += System.Diagnostics.Stopwatch.GetElapsedTime(start).TotalMilliseconds;
            if (!ready)
            {
                drops?.Retry();
                if (_frames > 0) _pendingDelta += delta;
                return 2;
            }
            drops?.Prepare();
            area.CheckPartyOwner(controlled);
            // Only presentation and glow accumulate waits. Actor clocks already
            // stepped with gameplay, including ticks without a drawable frame.
            delta += _pendingDelta;
            _pendingDelta = 0;
            timing = _timing;
            timing?.Begin();
            EnsureTarget(width, height);
            timing?.Animation();
            area.PreparePresentation(checked((uint)controlled), (float)delta);
            drops?.Camera();
            timing?.Camera();
            area.PresentCamera(nowMs, new Vector3((float)windX, (float)windY, (float)windZ));
            drops?.Ui();
            timing?.Fold();
            if (_config != null)
                _config.Queue(width, height, _loading != null || area.OptionsShown || _loginPanel != null);
            else
                _nui?.QueueWindows(width, height, _loading == null && !area.OptionsActive && area.HudVisible, _debug);
            if (driveKeys == null && driveCount != 0) throw new InvalidDataException("Missing world drive keys.");
            drops?.WorldRequest();
            using (WorkTrace.Begin("render.request"))
                AlloyRenderer.RequestWorld(vk, area.Scene, area.Camera, true, (float)delta, guiScale: (float)guiScale,
                    driveKeys: new ReadOnlySpan<int>(driveKeys, driveCount), driveWalk: driveWalk);
            drops?.Present();
            timing?.Present();
            long previous = vk.Presents;
            bool success;
            using (WorkTrace.Begin("render.present")) success = ScreenOwner.Present(_window.Handle);
            if (!success || AlloyGate.Failed || vk.Presents != previous + 1 || vk.Faults != 0)
                throw new InvalidOperationException($"Alloy failed to present frame {_frames}, {vk.Faults} Vulkan faults.");
            var presented = drops == null ? default : FrameDropLog.Stamp.Now(_chat?.Foreground);
            try
            {
                if (GobGlow.TexName(out bool final, out string glow) == 0 && final && glow.Length != 0)
                    throw new InvalidOperationException($"CX could not load highlight texture '{glow}'.");
                if (_loading != null) _loading.Presented();
                else
                {
                    area.DesktopNoticesPresented();
                    if (_streamingWindow != null) area.ObserveStreamingBar(_streamingWindow);
                    area.PartyPresented();
                    area.ConversationPresented();
                    if (LevelActive)
                    {
                        _levelPanel!.Presented(_levelNotice != null);
                        _levelNotice?.Presented();
                    }
                    area.OptionsPresented();
                    area.KeysPresented();
                    area.VideoPresented();
                    _loginPanel?.Presented();
                }
                timing?.Presented();
            }
            finally { FrameRegistry.Global.Run(FramePhase.PostPresent); }
            if (_interact?.Active?.AimError is { } error) throw new InvalidOperationException("CX aim input failed.", error);
            if (_interact?.Active?.TabError is { } targetError) throw new InvalidOperationException("CX target input failed.", targetError);
            if (_interact?.Active?.FeedbackError is { } feedback) throw new InvalidOperationException("CX action feedback failed.", feedback);
#if NWNANALOG_STANDALONE
            area.UiAudio?.Check();
#endif
            TexRegistry.CheckCatalogAccess();
            timing?.Window();
            bool aligned = _window.TryPlaceBelow(ref width, ref height, true);
            area.CameraPresented = aligned;
            area.WorldShown = aligned && _loading == null;
            if (area.WorldShown) drops?.Presented(presented, _frames + 1, area, vk);
            else drops?.Reset();
            if (area.WorldShown && area.Director != null) area.DirectorBoundary(width, height, delta, nowMs);
            _loadingShown = aligned && _loading != null;
            _loginShown = aligned && _loading == null && _loginPanel != null;
            _levelShown = aligned && LevelActive && !LevelCovered;
            timing?.Complete();
            if (area.WorldShown && WorkTrace.Active)
            {
                WorkTraceRender.Census();
                WorkTrace.Presented(_frames + 1, System.Diagnostics.Stopwatch.GetTimestamp(), FrameDropGap.ThreadTime());
            }
            if (++_frames == 1)
                _file!.WriteLine($"Presented generation {area.Generation}, {area.Count} tiles, {AlloyRenderer.HostDraws} draws, {width}x{height}.");
            drops?.Mark(FrameDropGap.Stage.AfterDraw);
            // A completed present counts even if the UI moved during it.
            return aligned ? 0 : 3;
        }
        catch (Exception error)
        {
            timing?.Cancel();
            return Fail(error);
        }
    }

    private static void DropCatalog()
    {
        // Settle CX's remaining work before releasing the catalog callbacks.
        try { TexRegistry.EndCatalog(); }
        finally
        {
            CX.Alloy.Seam.ObjectFns.ResourcePresent = ModelFeed.Present;
            if (ReferenceEquals(ModelCache.Source, _resources)) ModelCache.SetSource(null);
            _resources?.Dispose();
            _resources = null;
            _modelCheck = null;
        }
    }

    private static void AttachSurface(VkBackend vk, int width, int height)
    {
        if (_window == null)
        {
            _window = new SecondaryWindow(width, height, _ui);
            _window.AttachBelow(vk);
        }
    }

    private static void EnsureTarget(int width, int height)
    {
        PresentTarget.Ensure(width, height);
        if (AlloyGate.Failed) throw new InvalidOperationException(AlloyGate.CapabilityReason);
    }

    private static void ReleaseArea()
    {
        _area?.EndDirector("area_end");
        _window?.Hide();
        if (_area == null && _resources == null) return;
        try
        {
            if (_area == null)
            {
                LightmapBake.FinishAreaLoad(false);
                return;
            }
            try
            {
                try
                {
                    try
                    {
                        try
                        {
#if NWNANALOG_STANDALONE
                            try { _area.UiAudio?.Dispose(); }
                            finally
#endif
                            { if (!_area.AreaAcknowledged) LightmapBake.FinishAreaLoad(false); }
                        }
                        finally { CloseConfig(); }
                    }
                    finally
                    {
                        try { ReleaseLoading(); }
                        finally
                        {
                            try { DropLogin(); }
                            finally { DropLevel(); }
                        }
                    }
                    // Window registration and font faces belong to the UI host.
                    // Only its active input and native artwork belong to this area.
                    CX.Ui.KnobPanelService.Close();
                    CX.Ui.KnobPanelService.StandalonePanel?.ReleaseStandaloneArt();
                }
                finally
                {
                    try
                    {
                        try { ReleaseInteractArea(); }
                        finally { ReleaseSpells(); }
                    }
                    finally
                    {
                        try
                        {
                            try
                            {
                                try { ReleasePlates(); }
                                finally { ReleaseDialog(); }
                            }
                            finally { ReleaseChatArea(); }
                        }
                        finally
                        {
                            try
                            {
                                try { SuspendDebug(); }
                                finally { _nui?.ReleaseArea(); }
                            }
                            finally
                            {
                                var icons = _areaIcons;
                                _areaIcons = null;
                                icons?.Dispose();
                            }
                        }
                    }
                }
                _modelCheck?.ObserveScene(_area.Scene);
            }
            finally
            {
                try
                {
                    try { if (!AlloyWind.StandaloneScene.IsNull) AlloyWind.ReleaseStandalone(_area.Scene); }
                    finally { WindowInputs.ReleaseGlow(_area.Scene); }
                }
                finally
                {
                    try
                    {
                        EmitterSim.HostReset();
                        if (_ui == 0) _area.CheckChunkRelease(_log!, true);
                    }
                    finally { _area.Dispose(); }
                }
            }
        }
        finally
        {
            Weather.ResetArea(awaitingPlacement: false);
            Weather.SetTileset(default);
            FrameDrops?.Reset();
            _timing = null;
            _area = null;
            try
            {
                try { ReleasePointer(); }
                finally { AlloyEnvMap.DisconnectStandalone(); }
                // Release the outgoing bitmap font while its registry and source are live.
                TextAtlas.ContentEdge();
                // The module retires before the session catalog. Drop CX's
                // module texture while both the catalog and texture table are live.
                FrameSnapshot.ReleaseStandaloneNoise();
                int before = ModelCache.Resident;
                long evictions = ModelCache.Evictions;
                int observed = 0, survivors = 0;
                var referenced = _modelCheck?.Held(out observed);
                int lastFrame = AlloyRenderer.FrameSeq;
                int lastShadowFrame = CasterPass.ShadowObservation.Frame;
                bool presented = TextureRetirement.LeaveModule();
                if (!presented)
                {
                    // A failed or unpresented area can own catalog entries
                    // without ever reaching the renderer's module latch.
                    DbFeed.ModuleEdge(_log);
                    Programs.State.SpliceStale = true;
                }
                if (AlloyRenderer.FrameSeq != lastFrame || CasterPass.ShadowObservation.Frame != lastShadowFrame)
                    throw new InvalidOperationException("Module retirement advanced a CX frame or shadow pass.");
                if (_modelCheck != null) _log?.Info($"Standalone catalog retirement: presented={presented}, frame and shadow pass unchanged.");
                // Folding before eviction offers the outgoing tile meshes to MeshChart again
                // after the scene has revoked its jobs. Let CX free those ranges first.
                DbFeed.FoldFrame();
                // Detaching a parent in the name walk does not imply it survives
                // the subsequent eviction of its child. Check before SetSource clears.
                long evicted = ModelCache.Evictions - evictions;
                var held = _modelCheck?.Held(out survivors);
                long remaining = Math.Max(before - evicted, survivors);
                if (WorkTrace.Active)
                {
                    WorkTrace.Event("resource.models.retire.before", value: before);
                    WorkTrace.Event("resource.models.retire.evicted", value: evicted);
                    WorkTrace.Event("resource.models.retire.remaining", value: remaining);
                }
                var scene = _modelCheck?.AfterModuleEdge(_resources);
                _modelRetirement = new { before, evicted, remaining, indexed = ModelCache.Resident, observed, referenced, held, scene };
                if (scene != null) _log?.Info("NWNAnalog ownership before source release " + System.Text.Json.JsonSerializer.Serialize(scene));
                _log?.Info($"NWNAnalog model retirement before source release: {before} indexed, {evicted} evicted including parents, {remaining} remaining" +
                           (held == null ? "" : $", tracked {observed}, referenced before [{string.Join(", ", referenced!)}], held after [{string.Join(", ", held)}]"));
            }
            finally
            {
                // Include catalog retirement in the final partial frame, even
                // if a module or source release fails on the way out.
                try { DropCatalog(); }
                finally { WorkTrace.Stop(); }
            }
            CasterPass.ShadowObservation.EndArea();
            // The module and catalog have both retired. Release any remaining pages now.
            LightmapBake.ReleaseIdle();
            ++_retired;
        }
    }

    [UnmanagedCallersOnly]
    public static int Retire()
    {
        try
        {
            RequireOwner();
            if (_preMain != null || _preBrowser != null || _preLoadingView > 0) throw new InvalidOperationException("Area retirement during a menu presentation.");
            ReleaseArea();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void CloseRenderer()
    {
        try
        {
            try { ReleaseDevice(); }
            finally
            {
                try { ReleaseInteract(); }
                finally { _window?.Dispose(); }
            }
        }
        finally
        {
            // StartHost can create the device before it returns a handle.
            try { AlloyRenderer.CloseDevice(); }
            finally
            {
                var file = _file;
                if (_log != null) _log.Tap = null;
                WorkTrace.Stop();
                FrameDrops?.Dispose();
                FrameDrops = null;
                _file = null;
                _log = null;
                _ui = 0;
                _vk = null;
                _window = null;
                _menuSettingsCheck = null;
                _owner = 0;
                file?.Dispose();
            }
        }
    }

    [UnmanagedCallersOnly]
    public static int Shutdown()
    {
        try
        {
            if (_owner == 0) return 0;
            if (_owner != Environment.CurrentManagedThreadId) throw new InvalidOperationException("Shutdown on wrong thread.");
            try
            {
                ReleaseDebug();
                ReleaseStartupStatus();
                if (_preMain != null || _preBrowser != null || _preLoadingView > 0) ReleasePreMain();
                else ReleaseArea();
#if NWNANALOG_STANDALONE
                // Honor a last-second settings edit before CX's normal debounce expires.
                if (FrameDrops != null && Settings.Loaded) KnobFile.Flush();
#endif
            }
            finally
            {
                CloseRenderer();
                _lastDirector?.Completion.Wait(TimeSpan.FromSeconds(15));
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
