using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;

namespace NWNAnalog.Upgrade;

internal static class StartupCheck
{
    public static void Main(string[] args) => Run(args, null);

    internal static void CheckMenus(Action installed, Action<ExtenderLog, HookService> inventory) => Run(["--radial-only"], installed, inventory);

    private static void Run(string[] args, Action? installed, Action<ExtenderLog, HookService>? inventory = null)
    {
        bool window = args is ["--window"] or ["--show-window"];
        bool movies = args is ["--movie-window", _, _, _];
        bool client = movies || window || args is ["--session-textures"] or ["--texture", ..] or ["--material", _] or ["--profile"] or ["--device-only"] or ["--caster-original"] or ["--nui-status-original"];
        string root = Directory.CreateTempSubdirectory("cx-startup-").FullName;
        // Reuse only CX's own compiled shaders from an earlier isolated check.
        // A cold compilation can outlast the stock test's weather arrival window.
        if (args is ["--session-textures"] &&
            Environment.GetEnvironmentVariable("NWNANALOG_CHECK_SHADER_CACHE") is { Length: > 0 } prior)
        {
            var target = Directory.CreateDirectory(Path.Combine(root, "cache", "cx", "shaders"));
            foreach (string shader in Directory.EnumerateFiles(prior, "vk-*.spv"))
                File.Copy(shader, Path.Combine(target.FullName, Path.GetFileName(shader)));
        }
        string logs = NWNAnalog.AlloyHost.Program.ConfigureDirectories(profile: client ? Path.Combine(root, "settings") : null, dataRoot: root);
        ExtenderLog.MoveTo(logs);
        var log = new ExtenderLog();
        if (EngineLink.InClient() != client || SelfCheckGuard.Enabled == client)
            throw new InvalidOperationException("Unexpected client or self-check profile");
        Console.WriteLine($"CX boot logs in {logs}");
        if (args is ["--check-server-link"])
        {
            Console.WriteLine(NWNAnalog.AlloyHost.ServerLinkCheck.Run());
            return;
        }
        if (args is ["--check-inventory-focus"])
        {
            Console.WriteLine(NWNAnalog.AlloyHost.LiveArea.CheckInventoryFocus());
            return;
        }
        RustHost.Attach(log);
        if (args is ["--session-textures"] &&
            Environment.GetEnvironmentVariable("NWNANALOG_NUI_SOLVE_PROFILE") is { Length: > 0 } profile)
        {
            if (profile is not ("0" or "1")) throw new ArgumentException("Invalid isolated solver profile.");
            string cfg = Path.Combine(root, "settings", "cx.cfg");
            File.WriteAllText(cfg, $"perf.enabled={profile}\n");
            Settings.Load(log);
            if (!Settings.Existed || !Path.GetFullPath(Settings.Path).Equals(cfg, StringComparison.OrdinalIgnoreCase) ||
                Settings.Raw("perf.enabled") != profile || CX.Services.Perf.EnginePerfKnobs.Enabled.Boot != (profile == "1"))
                throw new InvalidDataException("CX missed the isolated solver boot profile.");
        }
        KnobGroup.Log = log;
        ShaderResource.Attach();
        if (args is ["--reject-unbound"])
        {
            try { RustHost.RequireStandaloneRecords(); }
            catch (InvalidDataException e) when (e.Message.StartsWith("Incomplete record layouts. Rust missing 1176,"))
            {
                Console.WriteLine(e.Message);
                return;
            }
            throw new InvalidDataException("The release library should have no standalone records.");
        }

        RustHost.RequireStandaloneRecords();
        Console.WriteLine("Standalone managed and native records available, no original executable selected.");
        if (args is ["--check-nwsync-reader"])
        {
            if (!NwSyncReader.SelfCheck(log))
                throw new InvalidDataException("CX NWSync reader self-check failed.");
            return;
        }
        if (args is ["--nwsync-store", var directory, var manifest, var resource, var typeText])
        {
            unsafe
            {
                NwSyncReader.Attach(log);
                try
                {
                    NwSyncReader.Open(manifest, directory);
                    bool before = NwSyncReader.Armed;
                    bool read = NwSyncReader.TryRead(System.Text.Encoding.ASCII.GetBytes(resource), ushort.Parse(typeText),
                        out var data, out int bytes, out var status);
                    try
                    {
                        Console.WriteLine($"CX store {resource} armed={before} read={read} status={status} bytes={bytes} " +
                            $"sqlite={CX.Engine.EngineFn.Sqlite3OpenV2 != null} zstd={CX.Engine.EngineFn.ZstdDecompressDCtx != null} " +
                            $"armedAfter={NwSyncReader.Armed}");
                        if (!read || data == null || bytes <= 0) Environment.ExitCode = 2;
                    }
                    finally { System.Runtime.InteropServices.NativeMemory.Free(data); }
                }
                finally
                {
                    NwSyncReader.Close();
                    NwSyncReader.CloseThread();
                }
            }
            return;
        }
        if (args is ["--trigger-picks", var exits])
        {
            TriggerPickCheck.Run(exits, log);
            return;
        }
        if (args is ["--trigger-original"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            new DbTriggersService().Initialize(log, owner.Hooks);
            bool chained = !ExtenderLog.TailHas("DbTriggers: a trigger hook did not chain");
            bool create;
            unsafe { create = CX.Engine.EngineFn.AurPartTriggerCreate != null; }
            bool hosts = owner.Hooks.RustHandle != 0 && FrameRegistry.Global.RustHandle != 0 && !FrameRegistry.Global.Sealed;
            bool initialized = RustHost.P17DbTriggerInit(owner.Hooks);
            Console.WriteLine($"CX trigger hosts={hosts} key={EngineLayout.KeyOk} originalInit={initialized}");
            if (!hosts || EngineLayout.KeyOk || initialized)
                throw new InvalidOperationException("Unexpected standalone trigger service context.");
            bool zero = RustHost.P17DbTriggerUpsert(0, 6, false);
            Console.WriteLine($"CX trigger original renderer={Renderer.On} chained={chained} create={create} zero={zero} live={DbTriggers.Count}");
            if (!Renderer.On || chained || create || zero || DbTriggers.Count != 0)
                throw new InvalidOperationException("Unexpected original trigger source in the standalone process.");
            if (!RustHost.StartWindowTriggers(owner.Hooks) || EngineLayout.KeyOk || DbTriggers.Count != 0)
                throw new InvalidOperationException("Standalone trigger registry startup failed.");
            Console.WriteLine("CX trigger standalone initialized without a game key or entries.");
            return;
        }
        if (args is ["--water-original"])
        {
            bool ready = PartTable.Resolve();
            Console.WriteLine($"CX water original resolved={ready} symbol={Native.Sym(SymbolMap.EnableBumpyWater)} bound={PartTable.BumpyWaterResolved} shiny={PartTable.BumpyWaterOn}");
            if (ready || PartTable.BumpyWaterResolved || PartTable.BumpyWaterOn)
                throw new InvalidDataException("Unexpected original-game part inputs in the standalone process.");
            return;
        }
        if (args is ["--material", var key])
        {
            MaterialInputCheck.Run(key, log);
            return;
        }
        if (args is ["--dialog-rows"] or ["--dialog-rows", _, _])
        {
            CX.Services.Dialog.DialogService.StockReplyRows.Check(
                args.Length == 3 ? args[1] : "First", args.Length == 3 ? args[2] : "Second");
            return;
        }
        if (args is ["--nui-status-original"])
        {
            // Isolated process only. The original initializer attempts game hooks.
            Settings.Load(log);
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            CX.Ui.UiCategory.Declare();
            var registry = CommandRegistry.Global;
            Console.WriteLine($"CX status gate={General.Commands.V} known={registry.Knows("/nui")}");
            if (!General.Commands.Enforce("1")) throw new InvalidDataException("Cannot open CX command gate.");
            try
            {
                bool known = registry.TryDispatch("/nui", out var before);
                int windows = CX.Ui.UiHost.Windows.Count();
                Console.WriteLine($"CX status before known={known} report={before?.Length} solverBroken={RustHost.NuiSolverBroken} windows={windows}");
                new CX.Services.Nui.NuiService().Initialize(log, owner.Hooks);
                bool dispatched = registry.TryDispatch("/nui", out var reply);
                Console.WriteLine($"CX status original dispatched={dispatched} solverBroken={RustHost.NuiSolverBroken} counting={CX.Services.Nui.NuiService.Activity.Counting} windows={CX.Ui.UiHost.Windows.Count() - windows} reply={reply}");
            }
            finally { General.Commands.Release(); }
            return;
        }
        if (args is ["--nui-widget-original"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            bool widget = RustHost.NuiWidgetInit(owner.Hooks, 0);
            bool hit = RustHost.NuiHitInit(owner.Hooks);
            var fields = NWNAnalog.AlloyHost.NuklearContext.WindowFields;
            var old = ClientBuilds.Offset("NkContext", "current").Windows;
            Console.WriteLine($"CX widget original render={widget} hit={hit} current={old}/{fields[1]} inactive=0x{fields[22]:x}");
            if (widget || hit || CX.Services.Nui.NuiService.Activity.Counting || CX.Services.Nui.NuiHitTest.Armed)
                throw new InvalidDataException("Original widget hooks active with no game.");
            return;
        }
        if (args is ["--nui-icons-original"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            CX.Services.Nui.NuiItemIcons.Init(log, owner.Hooks);
            List<(string, int)> images = [];
            try
            {
                Capabilities.Advertise((name, value) =>
                {
                    if (name is "cx_cap_itemicon" or "cx_cap_lookicon") images.Add((name, value));
                });
                if (images.Count != 0) throw new InvalidDataException("Original NUI icons armed without game hooks.");
                Capabilities.Refresh();
                if (!images.SequenceEqual([("cx_cap_itemicon", 0), ("cx_cap_lookicon", 0)]))
                    throw new InvalidDataException("Unexpected NUI registration.");
            }
            finally { Capabilities.DisconnectStandalone(); }
            Console.WriteLine("CX original NUI icons registered=2 available=0");
            return;
        }
        if (args is ["--login-original"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            if (RustHost.HotkeyHandshakeInit(owner.Hooks, 0, CX.Services.Hotkeys.HotkeyProtocol.AbuseContact))
                throw new InvalidDataException("The game login hook started without the game.");
            new CX.Services.Hotkeys.HotkeyHandshakeService().Initialize(log, owner.Hooks);
            if (!new Checker(log).ExpectFlushed()) throw new InvalidDataException("CX capabilities self-check failed.");
            Console.WriteLine($"CX original login hook=unavailable version={Capabilities.PackVersion(Product.Version)} live={Capabilities.Collect(Product.Version).Count}");
            foreach (var line in Directory.GetFiles(logs, "cx*.log").SelectMany(File.ReadLines))
                if (line.Contains("HandshakeService") || line.Contains("Capabilities.SelfCheck")) Console.WriteLine(line);
            return;
        }
        if (args is ["--login-standalone"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            new CX.Services.Camera.PhotoModeService().Initialize(log, owner.Hooks);
            LoginCheck.Run(log, installed: false);
            if (!new Checker(log).ExpectFlushed()) throw new InvalidDataException("CX login self-check failed.");
            return;
        }
        if (args is ["--server-receiver"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            new CX.Services.Camera.PhotoModeService().Initialize(log, owner.Hooks);
            ServerReceiverCheck.Run(log, owner.Hooks);
            if (!new Checker(log).ExpectFlushed()) throw new InvalidDataException("CX server receiver checks failed.");
            return;
        }
        if (args is ["--photo-startup"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            bool started = RustHost.FreeCamInit(owner.Hooks, 0, 0);
            new CX.Services.Camera.PhotoModeService().Initialize(log, owner.Hooks);
            var stats = RustHost.FreeCamStats();
            var result = RustHost.FreeCamToggle();
            bool registered = FrameRegistry.Global.Names(FramePhase.PostPresent).Contains("PhotoMode");
            bool panel = FrameRegistry.Global.Names(FramePhase.Start).Contains("PhotoPanel.tick");
            var commands = CommandRegistry.Global;
            bool closed = !commands.Knows("/photomode") && !commands.Knows("/pm");
            bool known;
            if (!General.Commands.Enforce("1")) throw new InvalidDataException("Missing command setting.");
            try
            {
                known = commands.Knows("/photomode") && commands.Knows("/pm") &&
                    commands.TryDispatch("/pm example words", out var answer) &&
                    answer?.Contains("nothing was sent") == true && !RustHost.FreeCamActive;
            }
            finally { General.Commands.Release(); }
            Console.WriteLine($"CX photo startup closed={closed} commands={known} armed={stats.Armed} outcome={result.Outcome} refusal={result.RefusalKind} present={registered} panel={panel} startup={started}");
            if (!closed || !known || stats.Armed != 0 || result.Outcome != 2 || result.RefusalKind != 0 || !registered || !panel || started)
                throw new InvalidDataException("Unexpected standalone Photo Mode admission.");
            if (!new Checker(log).ExpectFlushed()) throw new InvalidDataException("Photo mode checks failed.");
            foreach (var line in Directory.GetFiles(logs, "cx*.log").SelectMany(File.ReadLines))
                if (line.Contains("PhotoMode") || line.Contains("PhotoPanel")) Console.WriteLine(line);
            return;
        }
        if (args is ["--interact-original", var keysPath, var queuePath])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            if (!KnobFile.Holding) throw new InvalidOperationException("Interact checks require the boot hold.");
            bool door = CX.Services.Interact.DoorEdges.SelfCheck(log);
            bool transition = CX.Services.Interact.TransitionEdges.SelfCheck(log);
            bool cycle = CX.Services.Interact.ActivatableEdges.SelfCheck(log);
            bool priority = CX.Services.Interact.ChordWinner.SelfCheck(log);
            bool kept = CX.Services.Interact.InteractSettingsKept.SelfCheck(log);
            bool remaining = CX.Services.Interact.DoorApprovedExamples.SelfCheck(log) &
                CX.Services.Interact.FeedbackApprovedExamples.SelfCheck(log) &
                CX.Services.Interact.FeedbackEdges.SelfCheck(log) &
                CX.Services.Interact.LootApprovedExamples.SelfCheck(log) &
                CX.Services.Interact.LootEdges.SelfCheck(log) &
                CX.Services.Interact.PickUpApprovedExamples.SelfCheck(log) &
                CX.Services.Interact.PickUpEdges.SelfCheck(log) &
                CX.Services.Interact.TargetApprovedExamples.SelfCheck(log) &
                CX.Services.Interact.TargetEdges.SelfCheck(log) &
                CX.Services.Interact.TalkEdges.SelfCheck(log) &
                CX.Services.Interact.TalkApprovedExamples.SelfCheck(log) &
                CX.Services.Interact.TransitionApprovedExamples.SelfCheck(log);
            Console.WriteLine($"CX Interact original door={door} transition={transition} cycle={cycle} settings={kept} priority={priority} remaining={remaining}");
            using var notes = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(keysPath));
            var codes = notes.RootElement.GetProperty("settings_codes");
            var keys = notes.RootElement.GetProperty("settings_keys");
            var interactWindow = new KeyNames.WindowKeys(keys[15].GetUInt32(), keys[16].GetUInt32(), keys[17].GetUInt32(),
                keys[18].GetUInt32(), name => codes.GetProperty(name).GetInt32(),
                keyCode => notes.RootElement.GetProperty("settings_names").GetProperty(keyCode.ToString()).GetString()!);
            var world = CX.Services.Interact.InteractWorldDouble.Install();
            try
            {
                CX.Services.Interact.InteractKnobs.DoorKey.Set("F9");
                int doorCode = interactWindow.Code("F9");
                uint target = world.Door(4f, open: true, leadsAway: true);
                bool took = world.PressCode(doorCode);
                bool direct = world.ToggledDoors.SequenceEqual([target]);
                Console.WriteLine($"CX Interact F9 window={doorCode} original={KeyNames.Code("F9")} took={took} direct={direct}");
                if (doorCode <= 0 || interactWindow.Name(doorCode) != "F9" || took || direct || world.Walks.Count != 0)
                    throw new InvalidDataException("Recheck upstream Interact window key access.");
                int ctrl = interactWindow.Code("Ctrl");
                Console.WriteLine($"CX Interact Ctrl window={ctrl} originalModifier={KeyNames.IsModifier(ctrl)}");
                if (ctrl != interactWindow.Ctrl || KeyNames.IsModifier(ctrl))
                    throw new InvalidDataException("Recheck upstream modifier access.");
            }
            finally { CX.Services.Interact.InteractWorldDouble.Restore(); }
            InteractKeyCheck.Run(interactWindow, log);
            InteractObjectCheck.Run();
            new InteractKeymapCheck(notes.RootElement).Run(interactWindow);
            new InteractPressCheck().Run(queuePath, interactWindow);
            if (Environment.GetEnvironmentVariable("NWNANALOG_INTERACT_EXITS") is { Length: > 0 } exitPath)
                InteractObjectCheck.Exits(exitPath);
            if (!new Checker(log).ExpectFlushed() || !door || !transition || !cycle || !kept || !priority || !remaining)
                throw new InvalidDataException("Original Interact self-check failed.");
            return;
        }
        if (args is ["--drive-original"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            CX.Services.Camera.CameraKnobs.Declare();
            CX.Services.Camera.CameraDriveService.SelfCheck(log);
            bool started = RustHost.CameraDriveInit(owner.Hooks);
            var stats = RustHost.CameraDriveStats();
            Console.WriteLine($"CX drive original started={started} live={stats.Live} probe={stats.ProbeOk} sends={stats.Sends}");
            if (started || stats.Live != 0 || stats.ProbeOk != 0 || stats.Sends != 0)
                throw new InvalidDataException("Original-game drive hook active without the game.");
            if (!new Checker(log).ExpectFlushed()) throw new InvalidDataException("Drive checks failed.");
            foreach (var line in Directory.GetFiles(logs, "cx*.log").SelectMany(File.ReadLines))
                if (line.Contains("CameraDrive")) Console.WriteLine(line);
            return;
        }
        if (args is ["--weather-only"])
        {
            WeatherSessionCheck.Receiver();
            return;
        }
        if (args is ["--radial-only"])
        {
            using var owner = new NWNAnalog.AlloyHost.RendererSession(log);
            MenuActionCheck.Original(log, owner.Hooks);

            bool header = CX.Services.Radial.RadialIcons.Init(log);
            bool named;
            unsafe { named = CX.Ui.TextRig._aurGet != null && AurTex.Ready; }
            Console.WriteLine($"CX original menu art header={header} named={named}");
            if (header || named) throw new InvalidDataException("Unexpected original-game icon owner.");
            // Scan the mounted menu catalog before inventory self-checks start
            // UiHost drawing. CX budgets frame reads once UI frames exist.
            installed?.Invoke();
            InventoryEquipmentCheck.Original(log, owner.Hooks);
            inventory?.Invoke(log, owner.Hooks);
            if (!new Checker(log).ExpectFlushed() || AlloyDevice.VulkanMade != null)
                throw new InvalidDataException("CX menu checks need a flushed log and no device.");
            var lines = Directory.GetFiles(logs, "cx*.log").SelectMany(File.ReadLines).ToArray();
            if (inventory != null && lines.Count(l => l.Contains("[inv] act Aim ")) != 3)
                throw new InvalidDataException("Expected one ordinary double-click Aim per player admission.");
            if (inventory != null && lines.Count(l => l.Contains("[inv] act Unequip ")) != 12)
                throw new InvalidDataException("Expected three Ctrl-click policy cases and one placed unequip per admission.");
            foreach (string line in lines.Where(l => l.Contains("SelfCheck") || l.Contains("FAIL")))
                Console.WriteLine(line);
            foreach (string suite in new[] { "RadialTree", "RadialIcons", "RadialService", "SelfActions", "RadialPins",
                                             "RadialKeysApprovedExamples", "RadialKeysRegressions",
                                             "RadialSizeApprovedExamples", "RadialSizeRegressions",
                                             "PolicyRefusals", "ServerPolicy", "InventoryWindow", "WornSlot", "WornIds",
                                             "WornWarmup", "InventoryLabelState" })
                if (!lines.Any(l => l.Contains(suite + ".SelfCheck: passed")))
                    throw new InvalidDataException($"Missing passing {suite} self-check.");
            if (lines.Any(l => l.Contains("FAIL") && l.Contains("SelfCheck")))
                throw new InvalidDataException("CX menu self-check failed.");
            return;
        }
        if (args is ["--clock-only"])
        {
            FrameDelta.Resolve(log);
            ClockCheck.Run();
            return;
        }
        if (args is ["--gate-only"] or ["--gate-no-draw"] or ["--gate-stats"])
        {
            NWNAnalog.AlloyHost.WindowInputs.AttachClock();
            try
            {
                bool draw = args[0] != "--gate-no-draw";
                bool stats = args[0] == "--gate-stats";
                if (stats) Renderer.DrawHooks.Boot = DrawFunnelService.DrawModeStats;
                if (draw) SeamDraw.Install(log);
                if (AlloyGateInputs.HasWorldSource) throw new InvalidOperationException("Pass already attached");
                AlloyRenderer.DbArmPass(log);
                if (!AlloyGateInputs.HasWorldSource) throw new InvalidOperationException("Missing clock or world pass");
                AlloyGate.Arm(log);
                FrameRegistry.Global.Seal();
                FrameRegistry.Global.Run(FramePhase.Start);
                Console.WriteLine($"Gate={AlloyGate.Stand} mode={Renderer.DrawHooks.Boot} draw={DbFeed.Draw != null} pass={SeamDraw.Pass != null} clock={FrameDelta.Ready} reason={AlloyGate.Reason}");
                if (AlloyGate.Alloy || AlloyRenderer.ArmedForFrame || !FrameDelta.Ready ||
                    (DbFeed.Draw != null) != draw || SeamDraw.Pass == null || Renderer.DrawHooks.Boot !=
                    (stats ? DrawFunnelService.DrawModeStats : DrawFunnelService.DrawModeBatch))
                    throw new InvalidOperationException("Unexpected off-device gate state");
                var expected = stats ? AlloyStand.Choice : AlloyStand.Idle;
                if (AlloyGate.Stand != expected ||
                    !AlloyGate.Reason.Contains(stats ? "drawhooks" : draw ? "renderer never armed" : "scene draw", StringComparison.Ordinal))
                    throw new InvalidOperationException($"Unexpected gate verdict {AlloyGate.Stand}: {AlloyGate.Reason}");
                FrameRegistry.Global.Run(FramePhase.Start);
                if (AlloyGate.Stand != expected || FrameRegistry.Global.Names(FramePhase.Start).Count(n => n == "AlloyGate.verdict") != 1)
                    throw new InvalidOperationException("Gate changed unexpectedly or registered twice.");
                if (!new Checker(log).ExpectFlushed() || !ExtenderLog.TailHas("AlloyGate.SelfCheck: passed"))
                    throw new InvalidOperationException("AlloyGate self-check did not pass");
            }
            finally { NWNAnalog.AlloyHost.WindowInputs.DetachClock(); }
            if (AlloyGateInputs.HasWorldSource) throw new InvalidOperationException("Released clock still available");
            return;
        }
        if (args is ["--caster-original"])
        {
            using var original = new NWNAnalog.AlloyHost.RendererSession(log);
            CasterInputCheck.WithoutDatabase(log, original.Hooks);
            return;
        }
        if (args is ["--device-only"])
        {
            var device = AlloyDevice.Vulkan(log) ?? throw new InvalidOperationException("No Vulkan device");
            try
            {
                Console.WriteLine($"Fresh device faults={device.Faults} last={device.LastFault}");
                if (device.Faults != 0) throw new InvalidDataException("Fresh device reported faults");
                device.CopyDeviceCheck(log);
                Console.WriteLine($"After copy check faults={device.Faults} last={device.LastFault}");
                int afterCopy = device.Faults;
                device.TallyDeviceCheck(log);
                Console.WriteLine($"After tally check faults={device.Faults} last={device.LastFault}");
                if (!new Checker(log).ExpectFlushed() || !ExtenderLog.TailHas("copy check PASSED") ||
                    !ExtenderLog.TailHas("tally check PASSED") || afterCopy != 2 || device.Faults != afterCopy)
                    throw new InvalidDataException("Unexpected CX copy or tally result");
            }
            finally { AlloyDevice.Forget(); }
            return;
        }
        if (!client)
        {
            RustHost.SelfCheck(log);
            EngineLayout.SelfCheck(log);
            FrameRegistry.SelfCheck(log);
        }
        using var session = new NWNAnalog.AlloyHost.RendererSession(log);
        try
        {
            if (!client)
            {
                FrameDelta.Resolve(log);
                ClockCheck.Run();
            }
            if (args is ["--session-textures"]) DayNightSessionCheck.Original(session.Hooks);
            bool withClock = args is not ["--no-clock"];
            if (withClock) NWNAnalog.AlloyHost.WindowInputs.Attach();
            try
            {
                session.Initialize();
                if (args is ["--session-textures"]) InteractKeyCheck.BeforeArea(log);
                if (!withClock) throw new InvalidDataException("Clockless startup accepted");
            }
            catch (InvalidOperationException e) when (!withClock && e.Message == "CX declined the standalone renderer inputs.")
            {
                Console.WriteLine(e.Message);
            }
            if (client)
            {
                var vk = AlloyDevice.Vulkan(log) ?? throw new InvalidOperationException("No Vulkan device");
                if (vk.Faults != 0) throw new InvalidDataException($"Vulkan startup faults={vk.Faults}, last={vk.LastFault}");
                FramePump.Available = true;
                Console.WriteLine($"Client profile device faults={vk.Faults}");
                try { session.Initialize(); throw new InvalidDataException("Duplicate startup accepted"); }
                catch (InvalidOperationException e) when (e.Message.Contains("already committed")) { }
                CasterInputCheck.Started(log, session.Hooks);
                if (args is ["--session-textures"]) DayNightSessionCheck.WithoutArea();
                if (!GuiPass.Capturing || GuiPass.Screen(out _, out _))
                    throw new InvalidDataException("Expected the GUI to await its first viewport.");
                try
                {
                    NWNAnalog.AlloyHost.WindowInputs.BindGuiWindow(log, session.Hooks);
                    throw new InvalidDataException("Duplicate GUI window accepted.");
                }
                catch (InvalidOperationException e) when (e.Message == "Invalid CX GUI window owner.") { }
            }
            if (movies) NWNAnalog.AlloyHost.WindowInputs.InstallMovies(log, session.Hooks);
            if (args is ["--profile"]) QuickbarServiceCheck.Original(log, session.Hooks);
            if (args is ["--session-textures"]) PreviewViewportCheck.Install(log, session.Hooks);
            if (args is ["--session-textures"])
            {
                GearSessionCheck.Install(log, session.Hooks);
                EditSelect.Install(log, session.Hooks);
                SettingsKeyCheck.Install(log, session.Hooks);
                QuickbarServiceCheck.Install(log, session.Hooks);
                MenuActionCheck.Original(log, session.Hooks);
                MenuActionCheck.Install(log, session.Hooks);
                InventoryFrameCheck.Install(log, session.Hooks);
                TargetFrameCheck.Original(log, session.Hooks);
                NameplateWindowCheck.Inactive();
            }
            var frames = FrameRegistry.Global;
            if (client)
            {
                NWNAnalog.AlloyHost.FrameRegistryProbe.Check();
                Console.WriteLine("CX guarded callbacks preserved the stack, nested walks and recovery.");
            }
            if (withClock) frames.EnableStandaloneCallbackGuard();
            frames.Seal();
            if (withClock) NWNAnalog.AlloyHost.RendererSession.RequireShadowFrame();
            if (!frames.Sealed || SeamDraw.Pass == null || (DbFeed.Draw != null) != withClock ||
                frames.Names(FramePhase.Start).Count(n => n == "AlloyGate.verdict") != 1 ||
                frames.Names(FramePhase.PrePresent).Count(n => n == "SceneInputs.frameEdge") != (withClock ? 1 : 0) ||
                frames.Names(FramePhase.PrePresent).Count(n => n == "GuiPass.flush") != (withClock ? 1 : 0) ||
                frames.Names(FramePhase.PrePresent).Count(n => n == "SeamDraw.frame") != (withClock ? 1 : 0) ||
                frames.Names(FramePhase.PostPresent).Count(n => n == "AlloyRenderer.endFrame") != 1)
                throw new InvalidDataException("Missing or duplicate service registration");
            if (args is ["--session-textures"])
            {
                try
                {
                    NWNAnalog.AlloyHost.LiveClient.ExerciseTextureSession(log, session.Hooks);
                    MenuActionCheck.Release(log, session.Hooks);
                    QuickbarServiceCheck.Release(log, session.Hooks);
                }
                finally
                {
                    CX.Services.Inventory.InventoryService.ReleaseStandalone();
                    try { SettingsKeyCheck.Release(); }
                    finally { GearSessionCheck.Release(); }
                    try { PreviewViewportCheck.Release(); }
                    finally { NuiFlush.ReleaseStandalone(); }
                }
                PoseSessionCheck.WithoutGame(log, session.Hooks);
                return;
            }
            if (args is ["--texture", ..])
            {
                Console.WriteLine($"CX texture ownership armed={OwnedTextures.Armed}");
                MaterialInputCheck.Texture(args, log);
                return;
            }
            if (movies)
            {
                MovieWindowCheck.Run(args[1], args[2], args[3], root);
                return;
            }
            if (window)
            {
                WindowInputCheck.Run(log, visible: args is ["--show-window"]);
                return;
            }
            frames.Run(FramePhase.Start);
            if (client) ShaderInputCheck.Run(log);
            int before = AlloyRenderer.FrameSeq;
            frames.Run(FramePhase.PostPresent);
            Console.WriteLine($"Frame sequence {before} -> {AlloyRenderer.FrameSeq}, GL shim={RspShim.Armed}");
            Console.WriteLine($"Gate={AlloyGate.Stand} clock={FrameDelta.Ready} pump={FramePump.Available} reason={AlloyGate.Reason}");
            Console.WriteLine($"Pre-present {string.Join(",", FrameRegistry.Global.Names(FramePhase.PrePresent))}");
            Console.WriteLine($"Armed={AlloyRenderer.ArmedForFrame} skinning={AlloyRenderer.Skinning} pass={SeamDraw.Pass != null} draw={DbFeed.Draw != null}");
            Console.WriteLine($"Post-present {string.Join(",", FrameRegistry.Global.Names(FramePhase.PostPresent))}");
            if (!new Checker(log).ExpectFlushed())
                throw new IOException("CX startup log did not flush");
            string[] lines = Directory.GetFiles(logs, "cx*.log").SelectMany(File.ReadLines).ToArray();
            foreach (var line in lines.Where(s => s.Contains("SelfCheck") || s.Contains("engine symbols unresolved")))
                Console.WriteLine(line);
            if (lines.Any(s => s.Contains("FAIL", StringComparison.Ordinal) && s.Contains("selfcheck", StringComparison.OrdinalIgnoreCase)))
                throw new InvalidDataException("CX reported a self-check failure");
            if (!client)
            {
                if (withClock && !lines.Any(s => s.Contains("ShadowMath.SelfCheck: passed")))
                    throw new InvalidDataException("Missing scene input self-check");
                foreach (string suite in new[] { "FrameRegistry", "FramePump", "RustHost", "TexStream", "RspShim", "Weather", "TexRegistry.UploadApprovedExamples", "TexRegistry" })
                    if (!lines.Any(s => s.Contains(suite + ".SelfCheck: passed")))
                        throw new InvalidDataException($"No passing {suite} self-check");
            }
            if (client && (AlloyDevice.VulkanMade is not { Faults: 0 } || !FramePump.Available))
                throw new InvalidDataException("Client Vulkan device faulted");
            if (before != 0 || FrameDelta.Ready != withClock || RspShim.Armed || AlloyGate.Stand != AlloyStand.Idle ||
                AlloyRenderer.ArmedForFrame != withClock || AlloyRenderer.Skinning != withClock ||
                AlloyRenderer.FrameSeq != before + (withClock ? 1 : 0))
                throw new InvalidDataException("Unexpected standalone activation or frame advance");
            if (!withClock && !lines.Any(s => s.Contains("standalone startup requires")))
                throw new InvalidDataException("The missing clock did not reach source validation");
        }
        finally
        {
            try
            {
                if (args is ["--session-textures"])
                {
                    CX.Services.Radial.RadialService.ReleaseStandalone();
                    CX.Services.Quickbar.QuickbarService.ReleaseStandalone();
                }
            }
            finally
            {
                try
                {
                    try { if (movies) MovieService.ReleaseStandalone(shutdown: true); }
                    finally { NWNAnalog.AlloyHost.RendererSession.ReleaseDevice(); }
                }
                finally
                {
                    FramePump.Available = false;
                    try { NWNAnalog.AlloyHost.WindowInputs.DetachWindow(); }
                    finally { session.Dispose(); }
                }
            }
            if (window || args is ["--session-textures"]) FrameInputCheck.Released();
        }
        FrameInputCheck.Released();
        if (client) FrameInputCheck.ReopenSameSize();
        if (FrameDelta.Ready || FramePump.Available || AlloyDevice.VulkanMade != null)
            throw new InvalidOperationException("Renderer inputs or device retained");
        try { _ = session.Hooks; throw new InvalidDataException("Hook owner survived shutdown"); }
        catch (ObjectDisposedException) { }
        Console.WriteLine("Device, hook owner and frame clock released.");
    }
}
