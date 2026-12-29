using static NWNAnalog.AlloyHost.Nuklear;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Nui;
#if NWNANALOG_STANDALONE
using WindowItemCatalog = CX.Services.Radial.ItemArtwork;
#else
using WindowItemCatalog = CX.Services.Radial.RadialIcons;
using NuiWidgetInput = CX.Services.Nui.NuiService;
#endif
using CX.Services.NuiItems;

namespace NWNAnalog.AlloyHost;

// Use the same Vulkan submission guard as the other installed-scene checks.
internal sealed partial class LiveArea
{
    internal static void CheckNuiSubmission(VkBackend vk, InstalledScene scene, NuklearContext owner, bool populated)
    {
        var before = GuiTotals();
        long listed = NuiTrialDraws().Draws;
        long frames = NuiFlush.StandaloneFrames, commands = NuiFlush.StandaloneCommands;
        nuint queued = owner.Queued;
        if (!NuiFlush.StandaloneLive || !VkTextures.Resident(owner.Atlas) ||
            (queued != 0) != populated || GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0)
            throw new InvalidOperationException("Unexpected NUI input before the preview.");

        // PrePresent runs NuiFlush before SeamDraw partitions the native layers.
        // WaitSubmitted also submits the command lists held for this screen.
        AlloyRenderer.RecordPreview(vk, scene, false, 0f);
        if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.HostFrameHeld || vk.Faults != 0)
            throw new InvalidOperationException("The offscreen NUI frame did not complete.");
        FrameRegistry.Global.Run(FramePhase.PostPresent);
        var after = GuiTotals();
        long recorded = NuiFlush.StandaloneCommands - commands;
        int layers = NuiFlush.StandaloneLayers;
        long draws = after.Draws - before.Draws, submits = after.Submits - before.Submits;
        // The native module also runs UiHost. Its draw bands (including
        // window shadows) reach the same Vulkan pass outside GuiCapture.
        long captured = NuiTrialDraws().Draws - listed;
        int windows = 0;
#if NWNANALOG_STANDALONE
        if (LiveClient.HasGuiRuntime)
            foreach (var band in CX.Ui.UiHost.Layers) windows += CX.Ui.UiHostService.Windows(band).CmdN;
#endif
        Console.WriteLine($"NUI frame queue={queued}->{owner.Queued} commands={recorded} layers={layers} " +
            $"guiDraws={draws} submits={submits} atlasBytes={VkTextures.Bytes(owner.Atlas)} captured={captured} windows={windows}");
        if (!NuiFlush.StandaloneLive || NuiFlush.StandaloneFrames != frames + 1 ||
            (populated ? layers <= 0 || recorded < layers : layers != 0 || recorded != 0) ||
            submits != 1 || captured != recorded || draws != recorded + windows ||
            owner.Queued != 0 || !VkTextures.Resident(owner.Atlas) ||
            GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 || AlloyGate.Failed || vk.Faults != 0)
            throw new InvalidOperationException($"NUI recording or submission failed. captured={captured} commands={recorded} " +
                $"windows={windows} draws={draws} submits={submits} {NuiFlush.Stats()} {GuiPassVk.Stats()}");
    }
}

internal static class NuiInputCheck
{
    private static (Bounds Button, string? Click) Queue(nint ctx, string id, JsonElement layout,
                                                        int x, int y, bool down)
    {
        var root = layout.GetProperty("root");
        var geometry = layout.GetProperty("geometry");
        if (root.GetProperty("type").GetString() != "col") throw new InvalidDataException("Unexpected NUI layout.");
        Bounds bounds = new() {
            X = geometry.GetProperty("x").GetSingle(), Y = geometry.GetProperty("y").GetSingle(),
            W = geometry.GetProperty("w").GetSingle(), H = geometry.GetProperty("h").GetSingle()
        };
        string title = layout.GetProperty("title").GetString() ?? throw new InvalidDataException("Missing NUI title.");
        nk_input_begin(ctx);
        nk_input_motion(ctx, x, y);
        nk_input_button(ctx, Left, x, y, down ? 1 : 0);
        nk_input_end(ctx);
        Bounds button = default;
        string? click = null;
        bool open = nk_begin_titled(ctx, "JsonWindow::" + id, title, bounds, Border | Title) != 0;
        try
        {
            if (!open) throw new InvalidOperationException("Expected a visible native NUI resource.");
            nint window = nk_window_find(ctx, "JsonWindow::" + id);
            int ordinal = 0;
            foreach (var child in root.GetProperty("children").EnumerateArray())
            {
                // The immutable columns in these resources have no list rows.
                // Use their position within this exact native window as identity.
                ordinal++;
                string element = child.TryGetProperty("id", out var key) ? key.GetString()! : "";
                nk_layout_row_dynamic(ctx, child.GetProperty("height").GetSingle(), 1);
                if (element == "third") button = nk_widget_bounds(ctx);
                if (!NuiWidgetInput.RenderStandalone(ctx, window, ordinal, -1, false, false,
                    System.Text.Encoding.UTF8.GetBytes(element), [], () =>
                    {
                        switch (child.GetProperty("type").GetString())
                        {
                            case "label":
                                nk_label(ctx, child.GetProperty("value").GetString()!, TextLeft);
                                break;
                            case "button":
                                if (nk_button_label(ctx, child.GetProperty("label").GetString()!) != 0)
                                {
                                    if (click != null) throw new InvalidOperationException("Two buttons accepted one press.");
                                    click = element;
                                }
                                break;
                            default:
                                throw new InvalidDataException("Unexpected widget in the installed NUI child.");
                        }
                    }))
                    throw new InvalidOperationException("CX skipped a visible widget.");
            }
        }
        finally { nk_end(ctx); }
        return (button, click);
    }

    private static void CheckButton(VkBackend vk, InstalledScene scene, NuklearContext owner, JsonElement child)
    {
        var ctx = owner.Live.Context;
        string id = child.GetProperty("id").GetString()!;
        var layout = child.GetProperty("layout");
        var prior = NuiService.Activity.Drawn;
        var (b, initial) = Queue(ctx, id, layout, 0, 0, false);
        LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
        if (initial != null || b.W <= 0 || b.H <= 0)
            throw new InvalidOperationException("No unique native child button.");
        int x = (int)(b.X + b.W / 2), y = (int)(b.Y + b.H / 2);
        int clicks = 0;
        NuiHitTest.WatchTopWindow();
        foreach (bool down in new[] { false, true, true, false, false })
        {
            var (_, click) = Queue(ctx, id, layout, x, y, down);
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
            if (click == null) continue;
            if (click != "third") throw new InvalidOperationException("Nuklear activated the wrong button.");
            clicks++;
        }
        bool hit = NuiHitTest.TryGet(out var current);
        Console.WriteLine($"NUI input window={id} third={clicks} widgets={NuiService.Activity.Drawn - prior} " +
            $"counting={NuiService.Activity.Counting} hitArmed={NuiHitTest.Armed} hit={hit} row={current.Row}");
        if (clicks != 1) throw new InvalidOperationException($"NUI child activated {clicks} times.");
        if (!NuiService.Activity.Counting || !NuiHitTest.Armed || NuiService.Activity.Drawn - prior != 18 ||
            !hit || current.Window != nk_window_find(ctx, "JsonWindow::" + id) || current.Element != 2 ||
            current.Row != -1 || !current.Token().SequenceEqual("third"u8) || !current.Contains(x, y))
            throw new InvalidOperationException("CX did not publish the hovered server button.");
    }

    private static Bounds CheckWidgetLifetime(VkBackend vk, InstalledScene scene, NuklearContext owner, JsonElement child,
                                              Bounds? hover = null, bool priorHit = false)
    {
        nint ctx = owner.Live.Context;
        string name = "JsonWindow::" + child.GetProperty("id").GetString();
        var layout = child.GetProperty("layout");
        string title = layout.GetProperty("title").GetString()!;
        var geometry = layout.GetProperty("geometry");
        var bounds = new Bounds {
            X = geometry.GetProperty("x").GetSingle(), Y = geometry.GetProperty("y").GetSingle(),
            W = geometry.GetProperty("w").GetSingle(), H = geometry.GetProperty("h").GetSingle()
        };
        string label = layout.GetProperty("root").GetProperty("children")[0].GetProperty("value").GetString()!;
        nk_input_begin(ctx);
        Bounds failed = default;
        int x = hover is {} r ? (int)(r.X + r.W / 2) : 0;
        int y = hover is {} s ? (int)(s.Y + s.H / 2) : 0;
        nk_input_motion(ctx, x, y);
        nk_input_end(ctx);
        bool visible = nk_begin_titled(ctx, name, title, bounds, Border | Title) != 0;
        try
        {
            if (!visible) throw new InvalidOperationException("Missing NUI lifetime window.");
            nint window = nk_window_find(ctx, name);
            RustHost.NuiWidgetStatus(out _, out _, out _);
            nk_layout_space_begin(ctx, Static, bounds.H, priorHit ? 4 : 3);
            try
            {
                // Push the label below the current clip and require the real CX cull.
                nk_layout_space_push(ctx, new Bounds { X = 0, Y = 2 * bounds.H, W = 200, H = 35 });
                if (NuiWidgetInput.RenderStandalone(ctx, window, 1, -1, false, false, [], [],
                        () => throw new InvalidOperationException("CX ran a clipped label.")))
                    throw new InvalidOperationException("CX did not cull the clipped label.");
                var overlap = new Bounds { X = 0, Y = 0, W = 200, H = 35 };
                if (priorHit)
                {
                    var button = layout.GetProperty("root").GetProperty("children")[1];
                    nk_layout_space_push(ctx, overlap);
                    if (!NuiWidgetInput.RenderStandalone(ctx, window, 2, -1, false, false,
                            System.Text.Encoding.UTF8.GetBytes(button.GetProperty("id").GetString()!), [],
                            () => nk_button_label(ctx, button.GetProperty("label").GetString()!)))
                        throw new InvalidOperationException("CX rejected the button under the failing label.");
                }
                nk_layout_space_push(ctx, overlap);
                failed = nk_widget_bounds(ctx);
                if (hover.HasValue && (!NuiHitTest.OverCurrent(ctx) ||
                    !NuiHitTest.Contains(failed.X, failed.Y, failed.W, failed.H, x, y)))
                    throw new InvalidOperationException("The failing widget did not have the pointer.");
                var failure = new InvalidDataException("Widget body failed.");
                bool refused = false, propagated = false;
                try
                {
                    NuiWidgetInput.RenderStandalone(ctx, window, 1, -1, false, false, [], [], () => {
                        try { owner.Dispose(); }
                        catch (InvalidOperationException) { refused = true; }
                        throw failure;
                    });
                }
                catch (InvalidDataException ex) when (ReferenceEquals(ex, failure)) { propagated = true; }
                if (!refused || !propagated || owner.Live.Context != ctx || !VkTextures.Resident(owner.Atlas))
                    throw new InvalidOperationException("A widget lost its context or callback failure.");
                nk_layout_space_push(ctx, new Bounds { X = 0, Y = 35, W = 250, H = 35 });
                if (!NuiWidgetInput.RenderStandalone(ctx, window, 1, -1, false, false, [], [],
                        () => nk_label(ctx, label, TextLeft)))
                    throw new InvalidOperationException("CX rejected the next visible label.");
                RustHost.NuiWidgetStatus(out bool active, out long skipped, out long seen);
                if (!active || skipped != 1 || seen != (priorHit ? 4 : 3))
                    throw new InvalidOperationException($"Unexpected widget activity {active} {skipped}/{seen}.");
            }
            finally { nk_layout_space_end(ctx); }
        }
        finally { nk_end(ctx); }
        LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
        bool hit = NuiHitTest.TryGet(out var candidate);
        if (hit != priorHit || hit && (candidate.Element != 2 || !candidate.Token().SequenceEqual("third"u8)))
            throw new InvalidOperationException($"Incorrect post-failure hit. Expected prior={priorHit}, got {candidate.Element}.");
        Console.WriteLine($"NUI input cull=1 callback-error=propagated busy-release=refused visible-retry=drawn " +
            $"hover-failure={hover.HasValue} prior={priorHit} published={hit} element={candidate.Element}");
        return failed;
    }

    // Compare the resource-backed window to its policy-enabled test variant.
    // No policy writes here. CX alone owns registration, updates and release.
    private static void CheckPolicyInput(nint ctx, nint foreign, JsonDocument jui)
    {
        const string id = "grandchild";
        const string key = "nui.grandchild.opacity";
        const string background = "nui.grandchild.background";
        const string payload = """{"cx_policy":{"bind":"panel_policy"}}""";
        string source = jui.RootElement.GetRawText();
        var window = System.Text.Json.Nodes.JsonNode.Parse(source)!.AsObject();
        window["cx"] = System.Text.Json.Nodes.JsonNode.Parse(
            """{"opacity":0.85,"background":{"bind":"panel_bg"},"cardstyle":1}""");
        string json = window.ToJsonString();
        var plan = CxTranslate.Translate(id, json);
        var control = CxTranslate.Translate("", payload);
        if (plan.Headless || !control.Headless || control.PayloadBind != "panel_policy" ||
            !plan.Sets.Exists(s => s.Key == key && s.Value == "0.85") ||
            !plan.Sets.Exists(s => s.Key == background && s.Bind == "panel_bg") ||
            plan.Refused.Count != 1)
            throw new InvalidDataException("CX did not recognize the window policy inputs.");

        // Each admission has its own one-based document ordinal, including a
        // replacement with the same server window name.
        int documents = 0;
        var bindings = new List<string>();
        var refused = new List<(string Kind, string Key, string Value, string Reason)>();
        nint Open(string name, string contents, int expected)
        {
            nint owner = ++documents;
            int actual = CxWindows.OpenStandalone(ctx, owner, name, contents);
            if (actual != expected)
                throw new InvalidOperationException($"CX policy document {owner} returned {actual}, expected {expected}.");
            return owner;
        }
        void Tick(nint owner, params (string Name, string Json)[] updates) =>
            CxWindows.TickStandalone(ctx, owner, updates, bindings.Add,
                (kind, name, value, reason) => refused.Add((kind, name, value, reason)));
        static string? Value(string name) => ServerPolicy.TryGet(name, out var actual) ? actual : null;
        string Receipt() => $"Document {documents}, opacity={Value(key) ?? "absent"}, background={Value(background) ?? "absent"}, " +
            $"holds={ServerPolicy.Count}, binds=[{string.Join(", ", bindings)}], refusals=[{string.Join(", ", refused)}].";

        static void Rejected(Action attempt)
        {
            try { attempt(); }
            catch (InvalidOperationException) { return; }
            throw new InvalidOperationException("Invalid window policy operation accepted.");
        }

        var properties = Capabilities.Collect("0").Where(p => p.Name == "cx_cap_policy").ToArray();
        if (!RustHost.NuiCxArmed || properties.Length != 1 || properties[0].Value != 1 || ServerPolicy.Count != 0)
            throw new InvalidOperationException($"CX policy startup armed={RustHost.NuiCxArmed} " +
                $"capabilities=[{string.Join(", ", properties)}]. {Receipt()}");
        Open(id, source, 0);
        if (ServerPolicy.Count != 0) throw new InvalidOperationException("The original JUI acquired a policy.");
        nint first = Open(id, json, 1);
        if (Value(key) != "0.85" || Value(background) != null)
            throw new InvalidOperationException("Unexpected initial window holds. " + Receipt());
        Rejected(() => CxWindows.OpenStandalone(ctx, first, id, json));
        Rejected(() => CxWindows.CloseStandalone(foreign, first));
        Rejected(() => Tick(first, ("panel_bg", "0.1"), ("panel_bg", "")));
        if (Value(background) != null || bindings.Count != 0 || refused.Count != 0)
            throw new InvalidOperationException("A rejected batch changed the window. " + Receipt());
        Tick(first);
        if (bindings.Count != 1 || bindings[0] != "panel_bg" || refused.Count != 1 ||
            refused[0] != ("style", "cardstyle", "1", "cardstyle must be an object"))
            throw new InvalidOperationException("Missing CX policy registration or refusal. " + Receipt());
        Tick(first, ("panel_bg", "0.25"), ("panel_bg", "0.75"));
        if (Value(background) != "0.75" || bindings.Count != 1 || refused.Count != 1)
            throw new InvalidOperationException("CX lost ordered window updates or repeated a callback. " + Receipt());

        window["cx"] = System.Text.Json.Nodes.JsonNode.Parse("""{"opacity":0.5}""");
        nint replacement = Open(id, window.ToJsonString(), 1);
        CxWindows.CloseStandalone(ctx, first);
        Rejected(() => Tick(first));
        Rejected(() => CxWindows.CloseStandalone(ctx, first));
        if (Value(key) != "0.5" || Value(background) != null)
            throw new InvalidOperationException("Closing the old window violated replacement ownership. " + Receipt());
        CxWindows.CloseStandalone(ctx, replacement);
        if (ServerPolicy.Count != 0) throw new InvalidOperationException("A window hold survived its last owner. " + Receipt());

        // A headless hold survives its document. Only another policy input
        // releases it here, without ending the surrounding server session.
        nint session = Open("", payload, 2);
        Tick(session, ("panel_policy", """{"nui.grandchild.opacity":0.25}"""));
        CxWindows.CloseStandalone(ctx, session);
        if (bindings.Count != 2 || bindings[1] != "panel_policy" || Value(key) != "0.25")
            throw new InvalidOperationException("CX lost the bound session hold on document close. " + Receipt());
        nint release = Open("", payload, 2);
        Tick(release, ("panel_policy", """{"nui.grandchild.opacity":null}"""));
        CxWindows.CloseStandalone(ctx, release);
        if (bindings.Count != 3 || bindings[2] != "panel_policy" || refused.Count != 1 || ServerPolicy.Count != 0)
            throw new InvalidOperationException("The headless policy release was not applied cleanly. " + Receipt());
        nint bad = Open("", payload, 2);
        Tick(bad, ("panel_policy", "{"));
        if (refused.Count != 1 || ServerPolicy.Count != 0)
            throw new InvalidOperationException("A malformed payload changed policy or skipped the queue. " + Receipt());
        Tick(bad);
        Tick(bad);
        CxWindows.CloseStandalone(ctx, bad);
        if (refused.Count != 2 || refused[1].Key != "cx_policy" ||
            refused[1].Reason != "the policy update JSON could not be read")
            throw new InvalidOperationException("CX did not return a single deferred refusal. " + Receipt());

        // An application callback failure terminates that document. Never
        // retry consumed events or unwind past an unmanaged stack frame.
        foreach (bool failBind in new[] { true, false })
        {
            nint failing = Open(id, json, 1);
            var failure = new InvalidDataException("Reject this policy callback.");
            bool observed = false;
            try
            {
                CxWindows.TickStandalone(ctx, failing, [], _ =>
                {
                    Rejected(() => CxWindows.CloseStandalone(ctx, failing));
                    if (failBind) throw failure;
                }, (_, _, _, _) => throw (failBind ? new Exception("Unexpected refusal.") : failure));
            }
            catch (InvalidDataException ex) when (ReferenceEquals(ex, failure)) { observed = true; }
            finally { CxWindows.CloseStandalone(ctx, failing); }
            if (!observed || ServerPolicy.Count != 0)
                throw new InvalidOperationException("Policy callback escaped or leaked an active hold. " + Receipt());
        }

        // Keep the live hold on this last document through actual submission
        // and release the entire context without an explicit document close.
        nint drawn = Open(id, json, 1);
        Tick(drawn, ("panel_bg", "0.75"));
        if (Value(background) != "0.75" || Value(key) != "0.85")
            throw new InvalidOperationException("The final draw has no authored policy. " + Receipt());
        Console.WriteLine($"NUI input policy sets={plan.Sets.Count} refusals={refused.Count} binds={bindings.Count} " +
            $"headless={control.Headless} armed={RustHost.NuiCxArmed} announced={properties.Length} " +
            $"documents={documents} held={ServerPolicy.Count}");
    }

    private static void CheckRefusal(ExtenderLog log, byte[] font, float size)
    {
        try { using var rejected = new NuklearContext(log, font, size); }
        catch (ArgumentException) { return; }
        throw new InvalidOperationException("Invalid NUI font input accepted.");
    }

    private static void RejectOtherOwner(NuklearContext other)
    {
        bool duplicate = false, stale = false;
        try { other.Bind(); }
        catch (InvalidOperationException) { duplicate = true; }
        try { NuiFlush.UnbindStandalone(other.Live.Context); }
        catch (InvalidOperationException) { stale = true; }
        if (!duplicate || !stale || !NuiFlush.StandaloneLive)
            throw new InvalidOperationException("Another NUI context could replace or release the active one.");
    }

    internal static string Run(string juiPath, string keyPath, string childPath, string? installedLabel = null)
    {
        using var resources = new CX.MdlCheck.KeyBif(keyPath);
        using var child = JsonDocument.Parse(File.ReadAllBytes(childPath));
        using var jui = JsonDocument.Parse(File.ReadAllBytes(juiPath));
        using var ttf = typeof(Program).Assembly.GetManifestResourceStream("DejaVuSans")
            ?? throw new InvalidDataException("Missing the packaged UI font.");
        byte[] font = new byte[checked((int)ttf.Length)];
        ttf.ReadExactly(font);
        int policyRuns = 0;
        var log = new ExtenderLog { Tap = line => {
            if (line.Contains("NuiWindows: 'grandchild' background ", StringComparison.Ordinal)) policyRuns++;
            Program.PreviewLog(line);
        } };
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            using var scene = new InstalledScene(resources, "plc_x0_jar", log);
            TexRegistry.StartPreview(scene);
            PresentTarget.Ensure(1280, 800);
            WindowInputs.Publish(1f, 0f);
            if (!GuiPass.Capturing || !GuiPass.Screen(out int w, out int h) || w != 1280 || h != 800)
                throw new InvalidOperationException("Expected the real standalone GUI target.");
            CheckRefusal(log, [], 16f);
            CheckRefusal(log, font, float.NaN);
            CheckRefusal(log, font, 0f);
            var layout = NuklearContext.NativeLayout;
            Console.WriteLine($"Nuklear size=0x{layout.ContextSize:x} count=0x{layout.Count:x} offset=0x{layout.Offset:x} " +
                $"window.next=0x{layout.Next:x} hidden=0x{layout.Hidden:x}");
            using var first = new NuklearContext(log, font, 16f);
            using var second = new NuklearContext(log, font, 16f);
            // The server names this window grandchild. Exercise the actual
            // window and command layout, not just the context offsets.
            if (!string.IsNullOrEmpty(NuiKnobs.PolicyProbe.V))
                throw new InvalidOperationException("The policy draw must run without diagnostic overrides.");
            var announcements = new List<int>();
            var render = new List<int>();
            try
            {
                Capabilities.Advertise((name, value) => {
                    if (name == "cx_cap_policy") announcements.Add(value);
                    if (name == "cx_cap_nuirender") render.Add(value);
                });
#if NWNANALOG_STANDALONE
                // Window style decisions now come from Rust on the submitting thread.
                var previous = RustHost.RedirectThread(log);
                try { VerifyOwners(vk, scene, jui, child, first, second); }
                finally { RustHost.RedirectThread(previous); }
#else
                VerifyOwners(vk, scene, jui, child, first, second);
#endif
            }
            finally { Capabilities.DisconnectStandalone(); }
            if (!render.SequenceEqual(new[] { 1, 0, 1, 0 }))
                throw new InvalidOperationException($"NUI renderer announcements [{string.Join(", ", render)}].");
            if (!announcements.SequenceEqual(new[] { 1, 0, 1, 0 }))
                throw new InvalidOperationException($"Policy announcements [{string.Join(", ", announcements)}].");
            Console.WriteLine("NUI input policy transitions=1,0,1,0 stale=refused callback-failures=2 active-release=clean");
            ServerNuiCheck.Run(vk, scene, log, juiPath, Path.Combine(Path.GetDirectoryName(childPath)!, "session.json"), installedLabel);
            if (Capabilities.Collect("0").Any(p => p.Name is "cx_cap_itemicon" or "cx_cap_lookicon"))
                throw new InvalidOperationException("Retired NUI session retained an item capability.");
            CheckModelAnnouncements(log);
            // Only the native module run attaches the actual UI host.
            if (installedLabel != null)
            {
                CheckHeldAnnouncements(log);
                ServerNuiCheck.CheckDragLifetime(vk, scene, log, juiPath,
                    Path.Combine(Path.GetDirectoryName(childPath)!, "session.json"));
                CheckItemMenuInput(log, keyPath);
                CheckCardOwner(log);
            }
            if (policyRuns != 2) throw new InvalidOperationException($"Expected two CX window policy runs, got {policyRuns}.");
        }
        finally { AlloyRenderer.ClosePreview(); }
        if (AlloyDevice.VulkanMade != null || GuiPass.Capturing || GuiPassVk.Stats().Length != 0 ||
            NuiFlush.StandaloneLive || FrameDelta.Ready)
            throw new InvalidOperationException("The NUI preview retained its device or window.");
        return "NUI verified for two native owners with CX window policy, widget hits, one native button press, a submitted resource label and an empty frame each.";
    }

    private static void CheckCardOwner(ExtenderLog log)
    {
        static ServerNuiSession Connect(ExtenderLog logger)
        {
            var session = new ServerNuiSession(logger,
                _ => throw new InvalidOperationException("Unexpected card text lookup."), _ => false);
            session.StartHeld(logger);
            return session;
        }
        static string Versions() => string.Join(",", Capabilities.Collect("0")
            .Where(pair => pair.Name == "cx_cap_card").Select(pair => pair.Value));
        var before = CX.Ui.UiHost.Windows.ToArray();
        for (int i = 1; i <= 2; ++i)
        {
            using (var session = Connect(log))
            {
#if NWNANALOG_STANDALONE
                const string expected = "10";
#else
                const string expected = "9";
#endif
                if (Versions() != expected) throw new InvalidOperationException("Missing or duplicate card service.");
                WindowItemCatalog.BeginStandalone();
                try
                {
                    session.QueueWindows(1280, 800);
                    var window = CX.Services.Cards.CardService.StandaloneRead;
                    if (!window.Attached || !CX.Ui.UiHost.Windows.Except(before).Any(w => w.Layer == CX.Ui.UiLayer.AboveNui))
                        throw new InvalidOperationException("No CX card layer.");
                    Console.WriteLine($"NUI cards admission={i} attached={window.Attached} announced=[{Versions()}]");
                }
                finally
                {
                    session.ReleaseArea();
                    WindowItemCatalog.EndStandalone();
                }
            }
            if (Versions() != "" || CX.Services.Cards.CardService.Context != 0 ||
                CX.Services.Cards.CardService.StandaloneRead.Attached || CX.Ui.UiHost.Windows.Except(before).Any() ||
                CX.Services.Cards.CardRegistry.Count != 0)
                throw new InvalidOperationException("Card service survived teardown.");
        }
    }

    private static void CheckItemMenuInput(ExtenderLog log, string keyPath)
    {
        // The test preview opens only nwn_base. The installed skin is in
        // nwn_retail, and its named font is in the preview's actual catalog.
        using var retail = new CX.MdlCheck.KeyBif(Path.Combine(Path.GetDirectoryName(keyPath)!, "nwn_retail.key"));
        byte[] skin = retail.Read("nui_skin", 2076)
            ?? throw new InvalidOperationException("No installed NUI skin.");
        if (!NuiSkinFont.Parse(System.Text.Encoding.UTF8.GetString(skin), out string font, out float size))
            throw new InvalidOperationException("The installed skin did not name a font.");
        byte[] ttf = TexRegistry.ReadResourceBytes(font, NuiSkinFontLoad.TtfResType, out var why)
            ?? throw new InvalidOperationException("No installed NUI font. " + why);
        using var session = new ServerNuiSession(log,
            _ => throw new InvalidOperationException("Unexpected menu text lookup."), _ => false);
        session.StartHeld(log);
        CX.Ui.Window menu;
        WindowItemCatalog.BeginStandalone();
        try
        {
            session.QueueWindows(1280, 800);
            menu = ItemMenuService.MenuWindow ?? throw new InvalidOperationException("No native item menu.");
            if (!CX.Ui.UiHost.Windows.Contains(menu) || !ItemMenuPolicy.Set("rowheight", "26"))
                throw new InvalidOperationException("The CX menu never attached.");
            bool found = NuiSkinFontLoad.Read(font, NuiSkinFontLoad.TtfResType, out var actual, out string? reason, out var source);
            Console.WriteLine($"NUI menu direct font found={found} source={source} reason={reason}");
            if (!found || actual == null || !actual.AsSpan().SequenceEqual(ttf) || source != NuiSkinFontLoad.SourceOf(TexLoadRead.KindBif))
                throw new InvalidOperationException("The NUI skin reader lost the installed font.");
            float px = NuiSkinFontLoad.Ensure(log);
            if (px != 0) throw new InvalidOperationException("Base archive unexpectedly supplied a retail skin.");
            Console.WriteLine($"NUI menu skin={skin.Length} font={font} bytes={ttf.Length} size={size} loaded={px} registered={CX.Ui.UiHost.Windows.Contains(menu)}");
        }
        finally
        {
            session.ReleaseArea();
            WindowItemCatalog.EndStandalone();
        }
        if (ItemMenuPolicy.Menu.Look.RowHeight != 26 || ItemMenuService.MenuWindow != null ||
            CX.Ui.UiHost.Windows.Contains(menu) || ItemMenuService.IsOpen)
            throw new InvalidOperationException("The hidden menu did not release its window or lost its server style.");
        session.Dispose();
        if (ItemMenuPolicy.Menu.Look.RowHeight != 0 || Capabilities.Collect("0").Any(p => p.Name == "cx_cap_menu"))
            throw new InvalidOperationException("The retired menu kept its style or availability.");
        Console.WriteLine("NUI menu after removal attached=False retained=False advertised=False");
    }

    private static void CheckModelAnnouncements(ExtenderLog log)
    {
        const string name = "cx_cap_modelview";
        static void Expect(bool available)
        {
            var values = Capabilities.Collect("0").Where(p => p.Name == name).Select(p => p.Value);
            if (!values.SequenceEqual(available ? [9] : Array.Empty<int>()))
                throw new InvalidOperationException($"Unexpected modelview availability [{string.Join(",", values)}].");
        }

        static void Hold(Knob<bool> gate, bool available)
        {
            if (!gate.V || gate.Enforced) throw new InvalidOperationException("Model gate already held.");
            try
            {
                if (!gate.Enforce("0")) throw new InvalidOperationException("Model hold rejected.");
                Expect(available);
            }
            finally { if (gate.Enforced) gate.Release(); }
            Expect(true);
        }

        Expect(false);
        for (int i = 0; i < 2; i++)
        {
            using (var session = LiveClient.CreateServerNui(log))
            {
                Expect(true);
                List<int> sent = [];
                try
                {
                    Capabilities.Advertise((key, version) => { if (key == name) sent.Add(version); });
                    Hold(NuiKnobs.ModelView, false);
                    Hold(NuiKnobs.Enabled, false);
                    if (!sent.SequenceEqual(new[] { 9, 0, 9, 0, 9 }))
                        throw new InvalidOperationException($"NUI model announcements [{string.Join(",", sent)}].");
                }
                finally { Capabilities.DisconnectStandalone(); }
                Hold(NuiKnobs.ItemIcons, true);
            }
            Expect(false);
        }
        Console.WriteLine("NUI modelview: two admissions, each 9,0,9,0,9, disconnected.");
    }

    private static void CheckImageGates()
    {
        // This session supplies item disclosure and no look catalog.
        static void Expect(bool render, bool item)
        {
            var live = Capabilities.Collect("0");
            if (live.Count(p => p.Name == "cx_cap_nuirender" && p.Value == 1) != (render ? 1 : 0) ||
                live.Count(p => p.Name == "cx_cap_itemicon" && p.Value == 1) != (item ? 1 : 0) ||
                live.Any(p => p.Name is "cx_cap_lookicon" or "cx_cap_modelview"))
                throw new InvalidOperationException("Unexpected bound NUI image capabilities.");
        }

        static void Hold(Knob<bool> gate, bool render, bool item)
        {
            if (!gate.V || gate.Enforced) throw new InvalidOperationException("NUI gate is already held.");
            try
            {
                if (!gate.Enforce("0")) throw new InvalidOperationException("NUI hold rejected.");
                Expect(render, item);
            }
            finally { if (gate.Enforced) gate.Release(); }
            Expect(true, true);
        }

        Expect(true, true);
        Hold(NuiKnobs.ItemIcons, true, false);
        Hold(NuiKnobs.Enabled, false, false);
        Hold(Renderer.Gui, false, true);
    }

    // Exercise two consecutive native connections, including CX's own
    // change subscriptions. A temporary hold never writes player settings.
    private static void CheckHeldAnnouncements(ExtenderLog log)
    {
        static bool Held(string name) => name is "cx_cap_heldimage" or "cx_cap_heldpick";
        var knob = NuiKnobs.HeldImage;
        if (!knob.V || knob.Enforced || Capabilities.Collect("0").Any(p => Held(p.Name)))
            throw new InvalidOperationException("Expected a clean held-image service.");
        for (int i = 0; i < 2; ++i)
        {
            using (var session = new ServerNuiSession(log,
                _ => throw new InvalidOperationException("Unexpected text lookup."),
                _ => throw new InvalidOperationException("Unexpected item lookup.")))
            {
                // AtlasEpoch changes on an actual sheet rebuild, independently
                // of the size of the glyph set or the speed of this machine.
                int before = CX.Ui.TextRig.AtlasEpoch;
                session.StartHeld(log);
                int rebuilds = CX.Ui.TextRig.AtlasEpoch - before;
                Console.WriteLine($"NUI card startup admission={i + 1} atlasRebuilds={rebuilds}");
                if (rebuilds is < 0 or > 1)
                    throw new InvalidOperationException($"CX card startup rebuilt the font sheet {rebuilds} times.");
                if (CX.Services.Cards.CardService.Context != session.Owner.Live.Context)
                    throw new InvalidOperationException("CX card registration lost its NUI owner.");
                CheckImageGates();
                List<(string, int)> sent = [];
                List<int> drag = [], menus = [];
                try
                {
                    Capabilities.Advertise((name, value) =>
                    {
                        if (Held(name)) sent.Add((name, value));
                        if (name == "cx_cap_drag") drag.Add(value);
                        if (name == "cx_cap_menu") menus.Add(value);
                    });
                    Console.WriteLine($"NUI drag admission={i + 1} armed={NuiHitTest.Armed} announced=[{string.Join(",", drag)}]");
                    if (menus.Count != 1 || menus[0] != 1)
                        throw new InvalidOperationException("Expected one native menu capability per admission.");
                    if (drag.Count != 1 || drag[0] != 1)
                        throw new InvalidOperationException("Expected one native drag capability per admission.");
                    if (!knob.Enforce("0")) throw new InvalidOperationException("Held-image hold rejected.");
                    knob.Release();
                    if (!sent.SequenceEqual(new[] {
                        ("cx_cap_heldpick", 2), ("cx_cap_heldimage", 3),
                        ("cx_cap_heldpick", 0), ("cx_cap_heldimage", 0),
                        ("cx_cap_heldpick", 2), ("cx_cap_heldimage", 3) }))
                        throw new InvalidOperationException($"Held-image announcements [{string.Join(", ", sent)}].");
                }
                finally
                {
                    Capabilities.DisconnectStandalone();
                    if (knob.Enforced) knob.Release();
                }
            }
            if (CX.Services.Cards.CardService.Context != 0 || Capabilities.Collect("0").Any(p =>
                Held(p.Name) || p.Name is "cx_cap_drag" or "cx_cap_menu" or "cx_cap_card" or
                "cx_cap_nuirender" or "cx_cap_itemicon" or "cx_cap_lookicon" or "cx_cap_modelview"))
                throw new InvalidOperationException("Retired NUI session retained its card owner or a held-image capability.");
        }
        Console.WriteLine("NUI heldpick/heldimage: two admissions, each 2/3, 0/0, 2/3, disconnected.");
    }

    internal static string CheckLocalWindows()
    {
        StartupStatus.Check();
        DebugSelector.Check();
        NuklearContext.CheckLocalInput((ctx, finish) => CheckConfig(ctx, 1, 1280, 800, finish));
        NuklearContext.CheckLocalInput((ctx, finish) => CheckConfig(ctx, 2, 800, 600, finish));
        return "Local Nuklear input and command queues verified without a display.";
    }

    private static void CheckConfig(VkBackend vk, InstalledScene scene, NuklearContext owner, int view)
    {
        if (!GuiPass.Screen(out int width, out int height)) throw new InvalidOperationException("Missing CX screen.");
        CheckConfig(owner.Live.Context, view, width, height, populated => LiveArea.CheckNuiSubmission(vk, scene, owner, populated));
    }

    private static void CheckConfig(nint ctx, int view, int width, int height, Action<bool> finish)
    {
        // The two stock Game registrations are local. No JsonWindow or server
        // token participates in changing the draft or requesting cancellation.
        const string field = "show_pregenerated", locked = "host_challenge_ratings";
        static string Settings(bool value, bool covered = false, bool notices = false) => JsonSerializer.Serialize(new {
            fields = new[] {
                new { id = field, page = "Game", section = "General", label = "Show Pregenerated Characters",
                      kind = "check", value, disabled = false, reset = true },
                new { id = locked, page = "Game", section = "Ruleset", label = "Show Challenge Ratings",
                      kind = "check", value = true, disabled = true, reset = false }
            },
            canSave = true, canCancel = true, covered,
            licences = notices ? new { names = new[] { "Nuklear" }, body = "", selected = -1, external = false } : null
        });

        var window = new ConfigWindow();
        string name = "ConfigWindow/" + view;
        if (nk_window_find(ctx, name) != 0 ||
            window.Flags != 0 || window.Next() != null)
            throw new InvalidOperationException("Inherited a local settings window or event.");

        void Draw()
        {
            window.DeliverInput(ctx);
            nk_input_end(ctx);
            try { window.Draw(ctx, width, height); }
            finally { nk_input_begin(ctx); }
            finish(true);
            if ((window.Flags & 1) == 0 || nk_window_find(ctx, name) == 0)
                throw new InvalidOperationException("Missing native ConfigWindow after submission.");
        }

        (int X, int Y) Point(string id)
        {
            var b = window.BoundsFor(id);
            int x = (int)(b.X + b.W / 2), y = (int)(b.Y + b.H / 2);
            if (b.W <= 0 || b.H <= 0 || !window.Pointer(ctx, x, y, -1, false, 0))
                throw new InvalidOperationException($"No native Game Options hit for {id}.");
            return (x, y);
        }

        void Click(string id)
        {
            var (x, y) = Point(id);
            foreach (bool down in new[] { true, false })
            {
                if (!window.Pointer(ctx, x, y, Left, down, 0))
                    throw new InvalidOperationException($"Game Options lost {id} input.");
                Draw();
            }
        }

        JsonElement Expect(string id, JsonValueKind kind)
        {
            using var message = JsonDocument.Parse(window.Next() ??
                throw new InvalidOperationException($"Missing ConfigWindow {id} event."));
            var root = message.RootElement;
            if (root.GetProperty("id").GetString() != id || root.GetProperty("value").ValueKind != kind ||
                window.Next() != null)
                throw new InvalidOperationException($"Unexpected or duplicate ConfigWindow event for {id}.");
            return root.GetProperty("value").Clone();
        }

        void RetireInput()
        {
            window.CancelInput(ctx);
            finish(false);
            if (window.Flags != 0 || window.BoundsFor(field).W != 0 || window.Next() != null ||
                nk_input_is_mouse_down(nwn_nui_input(ctx), Left) != 0 || nk_window_find(ctx, name) != 0)
                throw new InvalidOperationException("The local settings window retained stale input or a native window.");
        }

        nk_input_begin(ctx);
        window.Accept(ctx, view, Settings(true));
        Draw();
        // At 800x600 the window fills the viewport, including the origin.
        var outer = window.BoundsFor("");
        if (window.Next() != null || outer.W <= 0 || outer.H <= 0 ||
            window.Pointer(ctx, (int)outer.X - 1, (int)outer.Y, -1, false, 0) ||
            !window.Pointer(ctx, (int)outer.X + 1, (int)outer.Y + 1, -1, false, 0))
            throw new InvalidOperationException("Game Options activated on admission or lost its hit boundary.");
        // Both edges and the next move can arrive before a single UI
        // submission. The later hover must not relocate the search press.
        var search = Point("@search");
        var hover = Point("@clear");
        if (!window.Pointer(ctx, search.X, search.Y, Left, true, 0) ||
            !window.Pointer(ctx, search.X, search.Y, Left, false, 0) ||
            !window.Pointer(ctx, hover.X, hover.Y, -2, false, 0))
            throw new InvalidOperationException("Missing queued Game Options pointer input.");
        Draw();
        Draw();
        Draw();
        if ((window.Flags & 2) == 0 || window.Next() != null)
            throw new InvalidOperationException("Subsequent motion displaced the queued Game Options search press.");
        Click(locked);
        if (window.Next() != null) throw new InvalidOperationException("A host-only setting changed.");
        Click(field);
        Expect(field, JsonValueKind.False);
        window.Accept(ctx, view, Settings(false));
        Draw();

        // Cover between receiving a press and submitting it to Nuklear.
        var (x, y) = Point("@reset/" + field);
        if (!window.Pointer(ctx, x, y, Left, true, 0) || (window.Flags & 4) == 0)
            throw new InvalidOperationException("No captured settings reset press.");
        window.Accept(ctx, view, Settings(false, covered: true));
        if (!window.Covered) throw new InvalidOperationException("Game Options ignored coverage.");
        RetireInput();
        if (window.Pointer(ctx, x, y, Left, false, 0))
            throw new InvalidOperationException("A covered settings window accepted a release.");
        window.Accept(ctx, view, Settings(false));
        Draw();
        if (window.Next() != null) throw new InvalidOperationException("Covered reset replayed after uncovering.");
        // Revoke a submitted action not yet received by the preferences owner.
        Click("@save");
        window.CancelInput(ctx);
        if (window.Next() != null) throw new InvalidOperationException("Save survived input cancellation.");
        Draw();
        (x, y) = Point("@licences");
        if (!window.Pointer(ctx, x, y, Left, true, 0)) throw new InvalidOperationException("Missing notices hit.");
        Draw();
        if (nk_input_is_mouse_down(nwn_nui_input(ctx), Left) == 0)
            throw new InvalidOperationException("Missing delivered native press.");
        Expect("@licences", JsonValueKind.Null);
        window.Accept(ctx, view, Settings(false, notices: true));
        if (nk_input_is_mouse_down(nwn_nui_input(ctx), Left) != 0 || window.Flags != 0)
            throw new InvalidOperationException("Notices inherited a native press.");
        Draw();
        Click("@back");
        Expect("@back", JsonValueKind.Null);
        window.Accept(ctx, view, Settings(false));
        Draw();
        Click("@cancel");
        Expect("@cancel", JsonValueKind.Null);
        RetireInput();

        // A separate local document shares the native context, but has no
        // settings, server window or save action. Exercise both CX owners.
        static string Inspector(int revision, int selected = -1, string filter = "", int pages = 1) => JsonSerializer.Serialize(new {
            title = "Entity inspector", covered = false,
            inspector = new {
                labels = new[] { "Creature", "Scenery" }, selected, filter, creaturesOnly = false,
                detail = selected < 0 ? "" : pages > 1 ? string.Concat(Enumerable.Repeat(
                    "{ \"kind\": \"Scenery\", \"name\": \"山\" }\n", 1300)) : "{\n  \"kind\": \"Scenery\"\n}",
                status = "2 results", canExport = selected >= 0, revision, listPages = pages, detailPages = pages
            }
        });
        window = new ConfigWindow();
        int inspectorView = view + 2;
        name = "ConfigWindow/" + inspectorView;
        window.Accept(ctx, inspectorView, Inspector(1));
        Draw();
        if (window.BoundsFor(field).W != 0 || window.BoundsFor("@save").W != 0)
            throw new InvalidOperationException("Inspector inherited a preference control.");
        // Both capture controls must remain reachable without selecting an entity.
        Point("@snapshot");
        Point("@take");
        var inspectorBounds = window.BoundsFor("");
        foreach (string control in new[] { "@snapshot", "@take" })
        {
            var b = window.BoundsFor(control);
            if (b.Y + b.H > inspectorBounds.Y + inspectorBounds.H || b.X + b.W > inspectorBounds.X + inspectorBounds.W)
                throw new InvalidOperationException($"Inspector clipped {control} at {width}x{height}.");
        }
        Click("@export");
        if (window.Next() != null) throw new InvalidOperationException("Export without a selection.");

        // Replace results while both pointer edges are waiting for a frame.
        (x, y) = Point("@select/1");
        if (!window.Pointer(ctx, x, y, Left, true, 0) || !window.Pointer(ctx, x, y, Left, false, 0))
            throw new InvalidOperationException("Missing queued inspector selection.");
        window.Accept(ctx, inspectorView, Inspector(2));
        Draw();
        Draw();
        if (window.Next() != null || nk_input_is_mouse_down(nwn_nui_input(ctx), Left) != 0)
            throw new InvalidOperationException("Inspector replayed a selection on refreshed results.");
        Click("@select/1");
        var pick = Expect("@select", JsonValueKind.Object);
        if (pick.GetProperty("index").GetInt32() != 1 || pick.GetProperty("revision").GetInt32() != 2)
            throw new InvalidOperationException("Inspector selection lost its row or revision.");
        window.Accept(ctx, inspectorView, Inspector(3, 1, pages: 3));
        Draw();
        Click("@detailNext");
        if (Expect("@detailNext", JsonValueKind.Number).GetInt32() != 3)
            throw new InvalidOperationException("Detail paging lost its revision.");
        Click("@listNext");
        if (Expect("@listNext", JsonValueKind.Number).GetInt32() != 3)
            throw new InvalidOperationException("List paging lost its revision.");
        window.Accept(ctx, inspectorView, Inspector(3, 1));
        Draw();
        Point("@detail");
        Click("@export");
        if (Expect("@export", JsonValueKind.Number).GetInt32() != 3)
            throw new InvalidOperationException("Inspector exported a stale revision.");
        Click("@export");
        window.Accept(ctx, inspectorView, Inspector(4));
        Draw();
        if (window.Next() != null) throw new InvalidOperationException("Inspector retained an undelivered export.");
        Click("@filter");
        if (!window.Key(ctx, 0, true, 'c', 0))
            throw new InvalidOperationException("Inspector filter did not acquire keyboard input.");
        Draw();
        if (Expect("@filter", JsonValueKind.String).GetString() != "c")
            throw new InvalidOperationException("Inspector filter lost its native edit.");
        window.Accept(ctx, inspectorView, Inspector(5, filter: "c"));
        Draw();
        if ((window.Flags & 2) == 0) throw new InvalidOperationException("Refreshing results blurred the filter.");
        Click("@creatures");
        Expect("@creatures", JsonValueKind.True);
        Click("@refresh");
        Expect("@refresh", JsonValueKind.Null);
        Click("@scenery");
        Expect("@scenery", JsonValueKind.Null);
        Click("@cancel");
        Expect("@cancel", JsonValueKind.Null);
        RetireInput();
        Console.WriteLine($"NUI Inspector view={inspectorView} select=1 stale=0 filter=1 export=1 retired=clean");

        // Exercise the local Storage controls without opening a cache or
        // dispatching a maintenance operation to the application.
        static string Storage(int revision, bool selected = false, bool confirm = false,
            bool working = false, bool canClose = true, int progress = -1) => JsonSerializer.Serialize(new {
            title = "NWSync Storage Manager", covered = false,
            storage = new {
                revision, modules = true, servers = true, sort = 0,
                sortLabels = new[] { "Stale", "Recent", "A-Z", "Z-A" },
                headers = new[] { "Name/Manifest", "Origin", "Last Played", "Unique Data" },
                rows = new[] {
                    new { name = "Installed", origin = "Module", played = "Never", size = "1 KB",
                        help = "Installed cache", selectable = false, selected = false },
                    new { name = "Download", origin = "Server", played = "Never", size = "2 KB",
                        help = "Client cache", selectable = true, selected }
                },
                status = "", summary = "3 KB", confirmation = confirm ? "Delete selected manifests?" : "",
                working, progress, canDelete = selected && !working, canClean = !working, canClose,
                captions = new { modules = "Modules", servers = "Servers", delete = "Delete selected",
                    clean = "Housekeeping", close = "Close", confirm = "OK", cancel = "Cancel",
                    title = "Delete all selected manifests" }
            }
        });
        void Revision(string action, int expected)
        {
            if (Expect(action, JsonValueKind.Number).GetInt32() != expected)
                throw new InvalidOperationException($"Storage action {action} lost its revision.");
        }
        window = new ConfigWindow();
        int storageView = view + 4;
        name = "ConfigWindow/" + storageView;
        window.Accept(ctx, storageView, Storage(1));
        Draw();
        Click("@row/0");
        Click("@delete");
        if (window.Next() != null || window.BoundsFor("@progress").W != 0)
            throw new InvalidOperationException("Storage accepted an installed row or empty deletion.");
        Click("@modules");
        Expect("@modules", JsonValueKind.False);
        Click("@servers");
        Expect("@servers", JsonValueKind.False);
        Click("@sort");
        Click("@sort/1");
        Revision("@sort", 1); // Zero-based index, not the persisted sort ID.

        (x, y) = Point("@row/1");
        if (!window.Pointer(ctx, x, y, Left, true, 0))
            throw new InvalidOperationException("Missing Storage row capture.");
        window.Accept(ctx, storageView, Storage(2));
        Draw();
        window.Pointer(ctx, x, y, Left, false, 0);
        Draw();
        if (window.Next() != null || (window.Flags & 4) != 0)
            throw new InvalidOperationException("Storage replayed a press on a new manifest list.");
        Click("@row/1");
        var row = Expect("@row", JsonValueKind.Object);
        if (row.GetProperty("index").GetInt32() != 1 || row.GetProperty("revision").GetInt32() != 2 ||
            !row.GetProperty("selected").GetBoolean())
            throw new InvalidOperationException("Storage changed the wrong client row.");
        window.Accept(ctx, storageView, Storage(3, selected: true));
        Draw();
        Click("@delete");
        Revision("@delete", 3);
        window.Accept(ctx, storageView, Storage(4, selected: true, confirm: true));
        Draw();
        if (window.BoundsFor("@row/1").W != 0 || window.BoundsFor("@delete").W != 0)
            throw new InvalidOperationException("Storage confirmation retained underlying actions.");
        Click("@cancel");
        Revision("@cancel", 4);
        window.Accept(ctx, storageView, Storage(5, selected: true));
        Draw();
        Click("@delete");
        Revision("@delete", 5);
        window.Accept(ctx, storageView, Storage(6, selected: true, confirm: true));
        Draw();
        Click("@confirm");
        Revision("@confirm", 6);
        window.Accept(ctx, storageView, Storage(7, working: true, canClose: false));
        Draw();
        Click("@cancel");
        Click("@row/1");
        if (window.Next() != null) throw new InvalidOperationException("Storage accepted input during deletion.");
        window.Accept(ctx, storageView, Storage(8));
        Draw();
        Click("@clean");
        Revision("@clean", 8);
        window.Accept(ctx, storageView, Storage(9, working: true, progress: 25));
        Draw();
        Point("@progress");
        (x, y) = Point("@cancel");
        if (!window.Pointer(ctx, x, y, Left, true, 0))
            throw new InvalidOperationException("Missing Storage maintenance Cancel press.");
        window.Accept(ctx, storageView, Storage(9, working: true, progress: 50));
        Draw();
        window.Pointer(ctx, x, y, Left, false, 0);
        Draw();
        Revision("@cancel", 9);
        window.Accept(ctx, storageView, Storage(10));
        Draw();
        Click("@cancel");
        Revision("@cancel", 10);
        RetireInput();
        Console.WriteLine($"NUI Storage view={storageView} filters=2 sort=1 row=1 stale=0 confirm=1 progress=1 retired=clean");

        // No file picker, user preferences or profile store participates in
        // these native control checks. Verify both revision domains.
        static string Tools(int tab, int revision, int modRevision = 1, int profile = 0, bool busy = false,
            bool queued = false, string draft = "") => JsonSerializer.Serialize(new {
            title = "Client Tools", covered = false,
            tools = new {
                tab, revision, enabled = false, folder = "", developmentStatus = "",
                targets = new[] { "Settings and keybindings only", "Include named HUD layouts" },
                target = 0, preview = "Settings", status = "", canExport = true, canImport = true,
                canApply = !queued, canRollback = true, canCancel = queued,
                mods = new {
                    profiles = new[] { "Original", "Custom" }, profile, name = draft,
                    available = new[] { "Sounds" }, ordered = new[] { "Models", "Textures", "Portraits" },
                    left = 0, right = 1, busy, status = "", details = "Sources", revision = modRevision
                }
            }
        });
        void RejectSwap(int activeView, string other)
        {
            try { window.Accept(ctx, activeView, other); }
            catch (InvalidOperationException) { return; }
            throw new InvalidOperationException("Swapped Client Tools and another live document.");
        }
        void ActionNumber(string action, int number)
        {
            Click(action);
            if (Expect(action, JsonValueKind.Number).GetInt32() != number)
                throw new InvalidOperationException($"Client Tools action {action} had the wrong revision.");
        }
        void IndexChoice(string id, int index, int revision)
        {
            Click(id + "/" + index);
            var choice = Expect(id, JsonValueKind.Object);
            if (choice.GetProperty("index").GetInt32() != index || choice.GetProperty("revision").GetInt32() != revision)
                throw new InvalidOperationException($"Client Tools choice {id} lost its index or revision.");
        }
        RejectSwap(storageView, Tools(0, 1));
        window = new ConfigWindow();
        int toolsView = view + 6;
        name = "ConfigWindow/" + toolsView;
        window.Accept(ctx, toolsView, Tools(0, 1));
        RejectSwap(toolsView, Settings(true));
        Draw();
        if (!window.ClientTools || window.BoundsFor("@save").W != 0)
            throw new InvalidOperationException("Client Tools lost its identity.");
        Click("@enabled");
        Expect("@enabled", JsonValueKind.True);
        ActionNumber("@folder", 1);
        Click("@tab/1");
        Revision("@tab", 1);
        window.Accept(ctx, toolsView, Tools(1, 2));
        Draw();
        if (window.BoundsFor("@folder").W != 0) throw new InvalidOperationException("Local Content survived tab switch.");
        Click("@target");
        IndexChoice("@target", 1, 2);
        Point("@preview");
        Click("@cancelQueue");
        if (window.Next() != null) throw new InvalidOperationException("Cancelled a missing queued change.");
        foreach (string action in new[] { "@export", "@import", "@rollback", "@apply" }) ActionNumber(action, 2);
        window.Accept(ctx, toolsView, Tools(1, 3, queued: true));
        Draw();
        Click("@apply");
        if (window.Next() != null) throw new InvalidOperationException("Replaced a queued transfer.");
        ActionNumber("@cancelQueue", 3);
        Click("@tab/2");
        Revision("@tab", 2);
        window.Accept(ctx, toolsView, Tools(2, 4, 11));
        Draw();
        Click("@rename");
        Click("@enable");
        if (window.Next() != null) throw new InvalidOperationException("Edited the Original profile.");
        Click("@profile");
        IndexChoice("@profile", 1, 11);
        window.Accept(ctx, toolsView, Tools(2, 4, 12, 1));
        Draw();
        (x, y) = Point("@available/0");
        if (!window.Pointer(ctx, x, y, Left, true, 0)) throw new InvalidOperationException("Lost source press.");
        window.Accept(ctx, toolsView, Tools(2, 4, 13, 1));
        Draw();
        window.Pointer(ctx, x, y, Left, false, 0);
        Draw();
        if (window.Next() != null) throw new InvalidOperationException("Replayed a stale mod source press.");
        IndexChoice("@available", 0, 13);
        IndexChoice("@ordered", 1, 13);
        Click("@name");
        if (!window.Key(ctx, 0, true, 'M', 0)) throw new InvalidOperationException("Missing profile edit focus.");
        Draw();
        if (Expect("@name", JsonValueKind.String).GetString() != "M")
            throw new InvalidOperationException("Lost profile name edit.");
        window.Accept(ctx, toolsView, Tools(2, 4, 14, 1, draft: "M"));
        Draw();
        Point("@details");
        foreach (string action in new[] { "@new", "@rename", "@enable", "@disable", "@raise", "@lower",
                                         "@modSave", "@original" })
            ActionNumber(action, 14);
        window.Accept(ctx, toolsView, Tools(2, 4, 15, 1, busy: true));
        Draw();
        Click("@modSave");
        Click("@ordered/1");
        if (window.Next() != null) throw new InvalidOperationException("Edited a busy profile.");
        Click("@tab/0");
        Revision("@tab", 0);
        window.Accept(ctx, toolsView, Tools(0, 5));
        Draw();
        ActionNumber("@cancel", 5);
        RetireInput();
        Console.WriteLine($"NUI Client Tools view={toolsView} tabs=3 transfer=1 profiles=1 stale=0 busy=0 retired=clean");
        Console.WriteLine($"NUI ConfigWindow view={view} queued-search=1 change=1 disabled=0 covered-reset=0 inherited-press=0 notices=1 cancel=1 retired=clean");
    }

    private static void VerifyOwners(VkBackend vk, InstalledScene scene, JsonDocument jui, JsonDocument child,
                                     NuklearContext first, NuklearContext second)
    {
        nint a = first.Live.Context, b = second.Live.Context;
        foreach (var owner in new[] { first, second })
        {
            uint atlas = owner.Atlas;
            if (owner.Queued != 0 || NuiFlush.StandaloneLive)
                throw new InvalidOperationException("Inherited a NUI owner or commands.");
            owner.Bind();
            if (owner == first) RejectOtherOwner(second);
            var failed = CheckWidgetLifetime(vk, scene, owner, child.RootElement);
            CheckWidgetLifetime(vk, scene, owner, child.RootElement, failed);
            CheckWidgetLifetime(vk, scene, owner, child.RootElement, failed, priorHit: true);
            CheckButton(vk, scene, owner, child.RootElement);
            CheckPolicyInput(owner.Live.Context, owner == first ? b : a, jui);
            Queue(owner.Live.Context, "grandchild", jui.RootElement, 0, 0, false);
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: true);
            if (NuiHitTest.TryGet(out _) || !NuiHitTest.TakeWindowGone())
                throw new InvalidOperationException("CX retained the previous window or pointer hit.");
            LiveArea.CheckNuiSubmission(vk, scene, owner, populated: false);
            CheckConfig(vk, scene, owner, owner == first ? 1 : 2);
            owner.Dispose();
            if (RustHost.NuiCxArmed || ServerPolicy.Count != 0 ||
                Capabilities.Collect("0").Any(p => p.Name == "cx_cap_policy"))
                throw new InvalidOperationException("CX retained an active policy service or hold after disposal.");
            if (NuiService.Activity.Counting || NuiHitTest.Armed || NuiHitTest.TryGet(out _) ||
                VkTextures.Has(atlas) || owner.Queued != 0 || vk.Faults != 0 || NuiFlush.StandaloneLive ||
                NuiFlush.StandaloneFrames != 0 || NuiFlush.StandaloneCommands != 0 || NuiFlush.StandaloneLayers != 0)
                throw new InvalidOperationException($"NUI retained a released context or texture. {NuiFlush.Stats()}");
            try { _ = owner.Live; }
            catch (ObjectDisposedException) { continue; }
            throw new InvalidOperationException("Released NUI context still accessible.");
        }
    }
}
