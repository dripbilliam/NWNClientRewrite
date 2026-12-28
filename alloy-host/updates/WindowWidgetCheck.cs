using CX.Alloy;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;
using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.Upgrade;

internal static class WindowWidgetCheck
{
    internal static void Run(ExtenderLog log, Action present, Func<NuklearContext> open, string helmet, WindowLookCheck inputs)
    {
        var path = Environment.GetEnvironmentVariable("NWNANALOG_CHECK_CHILD");
        if (string.IsNullOrEmpty(path)) return;
        using var json = JsonDocument.Parse(File.ReadAllBytes(path));
        var child = json.RootElement;
        if (!GuiPass.Screen(out int width, out int height))
            throw new InvalidDataException("Missing widget test surface.");
        if (NuiService.Activity.Counting || NuiHitTest.Armed || NuiHitTest.TryGetCurrent(out _))
            throw new InvalidDataException("Inherited widget state.");
        var before = CX.Ui.UiHost.Windows.ToArray();
        using var owner = open();
        nint ctx = owner.Live.Context;
        WindowSolverCheck.Start(log, ctx);
        WindowStatusCheck.Open();
        string id = child.GetProperty("id").GetString()!;
        var layout = child.GetProperty("layout");
        long frames = NuiFlush.StandaloneFrames, commands = NuiFlush.StandaloneCommands;
        long prior = NuiService.Activity.Drawn;
        int clicks = 0, opens = 0, identities = 0;
        Bounds bounds = default;
        var document = new ServerNuiWindow(ctx, 1, 1, id, layout.GetRawText(), Receive);
        using (var body = new ServerNuiBody(document, _ => throw new InvalidDataException("Unexpected TLK reference."),
                                            () => ++identities, NuiItemIcons.LoadStandalone))
        {
            body.InspectWidget = (token, row, box) => { if (token == "third" && row == -1) bounds = box; };
            Queue(0, 0, false);
            if (bounds.W <= 0 || bounds.H <= 0 || clicks != 0 || opens != 1)
                throw new InvalidDataException("Missing server child button.");
            // The installed window opens outside the small test surface. Move
            // the retained window without replacing its document or controls.
            var geometry = layout.GetProperty("geometry");
            float w = geometry.GetProperty("w").GetSingle(), h = geometry.GetProperty("h").GetSingle();
            nk_window_set_bounds(ctx, "JsonWindow::" + id,
                new Bounds { X = (width - w) / 2, Y = (height - h) / 2, W = w, H = h });
            bounds = default;
            Queue(0, 0, false);
            int x = (int)(bounds.X + bounds.W / 2), y = (int)(bounds.Y + bounds.H / 2);
            if (bounds.W <= 0 || bounds.H <= 0 || x < 0 || x >= width || y < 0 || y >= height)
                throw new InvalidDataException("The child button is outside the active surface.");
            NuiHitTest.WatchTopWindow();
            foreach (bool down in new[] { false, true, true, false, false }) Queue(x, y, down);
            bool hit = NuiHitTest.TryGet(out var current);
            Console.WriteLine($"CX widget child opens={opens} third={clicks} widgets={NuiService.Activity.Drawn - prior} " +
                $"armed={NuiHitTest.Armed} hit={hit} row={current.Row} frames={NuiFlush.StandaloneFrames - frames} " +
                $"commands={NuiFlush.StandaloneCommands - commands}");
            if (clicks != 1 || opens != 1 || identities != 4 || !NuiService.Activity.Counting ||
                !NuiHitTest.Armed || NuiService.Activity.Drawn - prior != 28 || !hit ||
                current.Window != nk_window_find(ctx, "JsonWindow::" + id) || current.Element != 3 ||
                current.Row != -1 || !current.Token().SequenceEqual("third"u8) || !current.Contains(x, y) ||
                NuiFlush.StandaloneFrames - frames != 7 || NuiFlush.StandaloneCommands <= commands || owner.Queued != 0)
                throw new InvalidDataException("Session did not publish the rendered child button.");

            WindowStatusCheck.Child();
            string windowName = "JsonWindow::" + id;
            if (!NuiKnobs.Enabled.V || !NuiKnobs.Snap.V || !NuiKnobs.FitScreen.V)
                throw new InvalidDataException("Missing CX window placement settings.");
            Span<NuiSnapRect> rectangles = stackalloc NuiSnapRect[64];
            var childWindow = new CX.Engine.NkWindow(nk_window_find(ctx, windowName));
            if (childWindow.IsNull) throw new InvalidDataException("Missing child window for placement.");
            var b = childWindow.Bounds;
            var normal = new Bounds { X = b[0], Y = b[1], W = b[2], H = b[3] };
            int count = RustHost.NuiPlaceRects(rectangles);
            nk_window_set_bounds(ctx, windowName, new Bounds { W = width + 40, H = height + 30 });
            Queue(x, y, false);
            Queue(x, y, false);
            if (nk_window_find(ctx, windowName) != childWindow.Ptr)
                throw new InvalidDataException("The live placement window changed.");
            Console.WriteLine($"CX placement child={normal.W}x{normal.H} rects={count} screen={width}x{height} " +
                $"before={width + 40}x{height + 30} after={b[2]}x{b[3]} active={RustHost.NuiPlacePlacing}");
            if (count != 1 || rectangles[0].X != normal.X || rectangles[0].Y != normal.Y ||
                rectangles[0].W != normal.W || rectangles[0].H != normal.H ||
                b[2] != width || b[3] != height || RustHost.NuiPlacePlacing)
                throw new InvalidDataException("CX did not exchange or fit the live server window.");
            try
            {
                NuiKnobs.FitScreen.SetTransient(false);
                NuiKnobs.Snap.SetTransient(false);
                nk_window_set_bounds(ctx, windowName, new Bounds { W = width + 40, H = height + 30 });
                Queue(x, y, false);
                if (b[2] != width + 40 || b[3] != height + 30 || RustHost.NuiPlaceRects(rectangles) != 0)
                    throw new InvalidDataException("CX ignored disabled placement settings.");
            }
            finally
            {
                NuiKnobs.Snap.SetTransient(true);
                NuiKnobs.FitScreen.SetTransient(true);
            }
            nk_window_set_bounds(ctx, windowName, normal);
            Queue(x, y, false);
            int tx = (int)normal.X + 50, ty = (int)normal.Y + 10;
            Queue(tx, ty, false);
            Queue(tx, ty, true);
            Queue(tx - 10, ty, true);
            bool placing = RustHost.NuiPlacePlacing && CX.Ui.WindowSnap.AnyPlacing;
            Queue(54, ty, true);
            float edge = b[0];
            Queue(54, ty, true, modifiers: WindowFieldKeys.Modifiers(true, false, false));
            float shifted = b[0];
            bool suppressed = CX.Ui.WindowSnap.Suppressed;
            Queue(54, ty, false);
            Console.WriteLine($"CX placement drag={placing} edge={edge} shift={shifted} released={!RustHost.NuiPlacePlacing}");
            if (!placing || edge != 0 || shifted != 4 || !suppressed || CX.Ui.WindowSnap.Suppressed || RustHost.NuiPlacePlacing)
                throw new InvalidDataException("CX placement did not own the edge, Shift or release.");
            nk_window_set_bounds(ctx, windowName, normal);
            Queue(x, y, false);

            Queue(tx, ty, false);
            Queue(tx, ty, true);
            Queue(tx - 10, ty, true);
            if (!RustHost.NuiPlacePlacing) throw new InvalidDataException("Missing second drag.");
            present();
            if (RustHost.NuiPlacePlacing || RustHost.NuiPlaceRects(rectangles) != 0)
                throw new InvalidDataException("Retained an interrupted server window drag.");
            NuiHitTest.WatchTopWindow();
            Queue(x, y, false);
            nk_window_set_bounds(ctx, windowName, normal);
            Queue(x, y, false);
            Queue(x, y, false);
            if (RustHost.NuiPlacePlacing || RustHost.NuiPlaceRects(rectangles) != 1)
                throw new InvalidDataException("Placement lost the resumed window.");
            Console.WriteLine("CX placement withdrawal=clean resumed=live");
            WindowFeedbackCheck.Run(ctx, x, y, fold =>
            {
                nk_window_collapse(ctx, "JsonWindow::" + id, fold ? 0 : 1);
                Queue(x, y, false, fold);
            }, present);
            HeldImageCheck.Press(owner, log, x, y, () => Queue(x, y, false));
            // The held service stopped its own watch. CX selects the window on the next flush.
            NuiHitTest.WatchTopWindow();
            Queue(x, y, false);
            HoverCardCheck.Run(log, ctx, () => Queue(x, y, false), helmet, inputs);

            void Queue(int mx, int my, bool down, bool folded = false, int modifiers = 0)
            {
                nk_input_begin(ctx);
                nk_input_motion(ctx, mx, my);
                nk_input_button(ctx, Left, mx, my, down ? 1 : 0);
                nk_input_end(ctx);
                body.Update();
                if (body.Draw(ctx, width, height, modifiers) == folded) throw new InvalidDataException("Unexpected child state.");
                present();
            }
        }
        present();
        if (NuiHitTest.TryGetCurrent(out _) || !NuiHitTest.TakeWindowGone() || NuiHitTest.TakeWindowGone())
            throw new InvalidDataException("CX retained a retired window or missed its withdrawal.");
        CheckCallbacks(owner, present);
        CheckStack(owner, present);
        WindowScrollCheck.RejectDuplicate(log, ctx);
        CheckHydration(owner.Live, path, width, height, present);
        owner.Dispose();
        WindowSolverCheck.Released(ctx);
        WindowColorCheck.Released(ctx);
        WindowStatusCheck.Released();
        if (NuiHapticsService.FeedbackOwner != 0 || NuiHapticsService.ReadFeedback() != default ||
            !before.SequenceEqual(CX.Ui.UiHost.Windows))
            throw new InvalidDataException("CX retained feedback after the child session.");
        if (NuiScrollbarsInput.cxrs_nui_scroll_detach(ctx) != 0)
            throw new InvalidDataException("CX accepted a stale scrollbar owner.");
        Console.WriteLine("CX feedback detached=clean");
        if (NuiService.Activity.Counting || NuiHitTest.Armed || NuiHitTest.TryGetCurrent(out _) || NuiHitTest.TakeWindowGone())
            throw new InvalidDataException("CX retained a widget owner.");
        Reject(() => NuiWidgetInput.Flush(ctx));
        Console.WriteLine("CX widget current=nested rollback=parent,empty occlusion=front image=released cull=1 busy=refused withdrawal=once released=true");

        void Receive(string packet, bool close)
        {
            using var message = JsonDocument.Parse(packet);
            var root = message.RootElement;
            if (close || root.GetProperty("serial").GetInt64() != 1 || root.GetProperty("token").GetInt32() != 1)
                throw new InvalidDataException("Wrong child lifetime.");
            foreach (var row in root.GetProperty("events").EnumerateArray())
            {
                string? token = row.GetProperty("element").GetString();
                switch (row.GetProperty("type").GetString())
                {
                    case "open" when token == "_window_": opens++; break;
                    case "click" when token == "third" && row.GetProperty("index").GetInt32() == -1: clicks++; break;
                    default: throw new InvalidDataException("Unexpected child event.");
                }
            }
        }
    }

    private static void CheckHydration(NuklearContext.Inputs input, string path, int width, int height, Action present)
    {
        nint ctx = input.Context;
        string session = Path.Combine(Path.GetDirectoryName(path)!, "session.json");
        var frames = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(session))!;
        using var create = JsonDocument.Parse(frames[6]);
        using var incoming = JsonDocument.Parse(frames[7]);
        var root = create.RootElement;
        int token = root.GetProperty("token").GetInt32();
        long serial = root.GetProperty("nativeSerial").GetInt64();
        string id = root.GetProperty("id").GetString()!;
        string layout = root.GetProperty("layout").GetRawText();
        if (id != "root" || root.GetProperty("kind").GetString() != "nui-create" ||
            incoming.RootElement.GetProperty("kind").GetString() != "nui-binds" ||
            !NuiKnobs.Enabled.V || !NuiKnobs.Loader.V || !GameGate.InGame)
            throw new InvalidDataException("Missing the server window or its live CX loader.");
        int opens = 0, identities = 0;
        void Receive(string packet, bool close)
        {
            using var json = JsonDocument.Parse(packet);
            var message = json.RootElement;
            if (close || message.GetProperty("token").GetInt32() != token || message.GetProperty("serial").GetInt64() != serial)
                throw new InvalidDataException("Wrong server window lifetime.");
            foreach (var row in message.GetProperty("events").EnumerateArray())
                if (row.GetProperty("type").GetString() == "open" && row.GetProperty("element").GetString() == "_window_")
                    ++opens;
        }
        int words = 0;
        string Word(uint reference)
        {
            ++words;
            return reference == 42 && Environment.GetEnvironmentVariable("NWNANALOG_NUI_TLK_42") is { Length: > 0 } label
                ? label : throw new InvalidDataException($"Missing installed NUI text {reference}.");
        }
        RustHost.NuiHydrationStatus(out int before, out ulong initial, out ulong overlays);
        using var document = new ServerNuiWindow(ctx, token, serial, id, layout, Receive);
        using var body = new ServerNuiBody(document, Word, () => ++identities, NuiItemIcons.LoadStandalone);
        RustHost.NuiHydrationStatus(out int opened, out _, out _);
        long prior = NuiService.Activity.Drawn;
        body.Update();
        RustHost.NuiHydrationStatus(out int tick, out ulong held, out _);
        Console.WriteLine($"CX hydration root before={before} opened={opened} tick={tick} held={held - initial} open={opens}");
        if (before != 0 || opened != 1 || tick != 1 || held - initial != 1 || opens != 1 || Draw())
            throw new InvalidDataException("The bound server window did not send its open while held.");
        present();
        if (NuiService.Activity.Drawn != prior || identities != 0 || words != 0 || body.HeldImages != 0)
            throw new InvalidDataException("A held window rendered a widget.");
        // No 55/4 yet. Let the real CX clock advance past the initial hold.
        Thread.Sleep(230);
        body.Update();
        RustHost.NuiHydrationStatus(out int pending, out _, out ulong shown);
        Span<RustNuiLoadingRect> rects = stackalloc RustNuiLoadingRect[2];
        bool framed = Draw();
        int count = RustHost.NuiHydrationRects(rects);
        Console.WriteLine($"CX hydration pending={pending} shown={shown - overlays} framed={framed} rects={count} widgets={NuiService.Activity.Drawn - prior}");
        if (pending != 1 || shown - overlays != 1 || !framed || count != 1 || rects[0].W <= 0 || rects[0].H <= 0 ||
            NuiService.Activity.Drawn != prior || identities != 0 || opens != 1)
            throw new InvalidDataException("CX did not suppress the unbound controls inside the loading frame.");
        // The first capture can have zero elapsed time. CX's own fade
        // deliberately emits no fills at that instant. Observe a later frame.
        uint firstElapsed = rects[0].ElapsedMs;
        present();
        if (RustHost.NuiHydrationRects(rects) != 0)
            throw new InvalidDataException("CX returned a rectangle from a cleared Nuklear sequence.");
        Thread.Sleep(65);
        body.Update();
        if (!Draw() || RustHost.NuiHydrationRects(rects) != 1 || NuiService.Activity.Drawn != prior)
            throw new InvalidDataException("The pending window lost its next loading frame.");
        present();
        var feedback = NuiHapticsService.ReadFeedback();
        Console.WriteLine($"CX hydration fade first={firstElapsed} current={rects[0].ElapsedMs} vertices={feedback.Feedback?.VertexCount} " +
            $"held={feedback.Held} pulse={feedback.Pulse} stale={RustHost.NuiHydrationRects(rects)}");
        if (words != 0 || body.HeldImages != 0 || feedback.Held || feedback.Pulse ||
            feedback.Feedback == null || feedback.Press == null ||
            !WindowFeedbackCheck.Submitted(feedback.Press, feedback.Feedback) || RustHost.NuiHydrationRects(rects) != 0)
            throw new InvalidDataException("CX lost the loading overlay or retained stale rectangles.");
        WindowStatusCheck.Loading();
        int vertices = feedback.Feedback.VertexCount;
        int updates = 0;
        foreach (var entry in incoming.RootElement.GetProperty("updates").EnumerateArray())
        {
            if (entry.GetProperty("token").GetInt32() != token || entry.GetProperty("nativeSerial").GetInt64() != serial)
                throw new InvalidDataException("The module update belongs to another window.");
            document.Update(entry.GetProperty("bind").GetString()!, entry.GetProperty("value"));
            ++updates;
        }
        body.Update();
        var solver = new WindowSolverCheck();
        body.InspectWidget = solver.Observe;
        RustHost.NuiSolverStatus();
        RustHost.NuiFastSolverStatus();
        RustHost.NuiHydrationStatus(out int ready, out _, out _);
        if (ready != 0 || updates != 17 || !Draw() || identities == 0 || NuiService.Activity.Drawn <= prior ||
            RustHost.NuiHydrationRects(rects) != 0 || opens != 1)
            throw new InvalidDataException("CX did not reveal the original document on its ordered bind batch.");
        present();
        if (words == 0 || body.HeldImages == 0 ||
            document.ReadBinding("caption").GetString() != "Native open event accepted")
            throw new InvalidDataException("The released window did not consume the installed text, binding and artwork.");
        if (WindowFeedbackCheck.Submitted(feedback.Press, feedback.Feedback))
            throw new InvalidDataException("Loading feedback survived settlement.");
        solver.Check(body);
        solver.Rebind(ctx, body, width, height, frames[8], Draw, present);
        WindowColorCheck.Run(input, body, path, frames[8], Draw, present);
        WindowScrollCheck.Run(ctx, body, width, height, present);
        WindowStatusCheck.Settled();
        using var destroy = JsonDocument.Parse(frames[11]);
        var removed = destroy.RootElement;
        if (removed.GetProperty("kind").GetString() != "nui-destroy" ||
            removed.GetProperty("nativeSerial").GetInt64() != serial || removed.GetProperty("token").GetInt32() != token)
            throw new InvalidDataException("Unexpected module window withdrawal.");
        body.Dispose();
        if (body.LayoutGroups != 0) throw new InvalidDataException("Native NUI layouts survived their root.");
        WindowSolverCheck.RequireTracked(ctx, 0);
        Console.WriteLine($"CX solver disposed groups={body.LayoutGroups} tracked={NuiSolverInput.cxrs_nui_group_count(ctx)}");
        present();
        Reject(() => NuiHydration.Loading(ctx, (nint)serial));
        Reject(() => CxWindows.TickStandalone(ctx, (nint)serial, [], _ => { }, (_, _, _, _) => { }));
        Reject(() => CxWindows.CloseStandalone(ctx, (nint)serial));
        Console.WriteLine($"CX hydration overlay={vertices} binds={updates} ready={ready} widgets={identities} opened={opens} stale=refused");

        // Reopen the same module document with fresh server identities.
        // A closed hold must leave no tracking for its replacement. The
        // loader knob must release an existing hold and decline new ones.
        ServerNuiWindow Reopen(long owner) => new(ctx, token, owner, id, layout,
            (_, _) => throw new InvalidDataException("Unexpected policy event."));
        using (var withdrawn = Reopen(serial + 1))
        {
            Reject(() => CxWindows.OpenStandalone(ctx, (nint)withdrawn.Serial, id, layout));
            withdrawn.Tick();
            if (!withdrawn.Closed) throw new InvalidDataException("A bound replacement was not held.");
        }
        RustHost.NuiHydrationStatus(out int retired, out _, out _);
        if (retired != 0) throw new InvalidDataException("Closing a held server window retained its slot.");
        using var next = Reopen(serial + 2);
        // Exercise an ordinary list that fits a 55/4 frame but is larger
        // than CX's independent policy-text limit. Use the module's row data.
        var rows = incoming.RootElement.GetProperty("updates").EnumerateArray()
            .Single(row => row.GetProperty("bind").GetString() == "names").GetProperty("value");
        var large = JsonSerializer.SerializeToElement(Enumerable.Range(0, 6)
            .SelectMany(_ => rows.EnumerateArray()));
        int bytes = System.Text.Encoding.UTF8.GetByteCount(large.GetRawText());
        if (bytes <= 200_000 || bytes >= 1024 * 1024)
            throw new InvalidDataException($"Unexpected list input size {bytes}.");
        next.Update("names", large);
        next.Tick();
        if (!next.Closed || next.ReadBinding("names").GetArrayLength() != rows.GetArrayLength() * 6)
            throw new InvalidDataException("Lost the large list or its pending window.");
        Console.WriteLine($"CX hydration name-only rows={large.GetArrayLength()} bytes={bytes} held=True");
        try
        {
            NuiKnobs.Loader.SetTransient(false);
            next.Tick();
            using var disabled = Reopen(serial + 3);
            disabled.Tick();
            RustHost.NuiHydrationStatus(out int active, out _, out _);
            if (next.Closed || disabled.Closed || active != 0)
                throw new InvalidDataException("A disabled loader retained a server window.");
        }
        finally { NuiKnobs.Loader.SetTransient(true); }
        Console.WriteLine("CX hydration ordinary duplicate=refused withdrawn=clean disabled=released,skipped");

        // A name outside the native reader's range must not consume the
        // following rows. CX alone determines whether all content arrived.
        using var batch = Reopen(serial + 4);
        int index = 0;
        foreach (var entry in incoming.RootElement.GetProperty("updates").EnumerateArray())
        {
            if (++index == 4) batch.Update(new string('x', 200_001), entry.GetProperty("value"));
            batch.Update(entry.GetProperty("bind").GetString()!, entry.GetProperty("value"));
        }
        batch.Tick();
        RustHost.NuiHydrationStatus(out int remaining, out _, out _);
        if (remaining != 0 || batch.Closed)
            throw new InvalidDataException("The window lost valid binds beside a rejected name.");
        Console.WriteLine("CX hydration oversized name=skipped valid=17 ready=immediate");

        bool Draw()
        {
            nk_input_begin(ctx);
            nk_input_motion(ctx, 0, 0);
            nk_input_end(ctx);
            return body.Draw(ctx, width, height);
        }
    }

    private static void Reject(Action action)
    {
        try { action(); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Accepted a stale or busy owner.");
    }

    private static void CheckStack(NuklearContext owner, Action present)
    {
        // Sample a real Nuklear image command. No model view owns this context.
        var ctx = owner.Live.Context;
        var rect = new Bounds { X = 10, Y = 10, W = 240, H = 155 };
        const string top = "JsonWindow::front";
        RustHost.NuiSpotWatch(0, owner.Atlas);
        bool retained = false;
        try
        {
            for (int frame = 0; frame < 2; ++frame)
            {
                nk_input_begin(ctx);
                nk_input_motion(ctx, 65, 65);
                nk_input_end(ctx);
                Draw("JsonWindow::back", 9, false);
                Draw(top, 10, true);
                retained = true;
                present();
                if (!NuiHitTest.TryGet(out var hit) || hit.Window != nk_window_find(ctx, top) ||
                    hit.Element != 10 || !hit.Token().SequenceEqual("front"u8) ||
                    !RustHost.NuiSpotPointerOn(0))
                    throw new InvalidDataException("Lost the front window or its image.");
            }

            nk_input_begin(ctx);
            nk_input_motion(ctx, 65, 65);
            nk_input_end(ctx);
            present();
            if (RustHost.NuiSpotPointerOn(0) || NuiHitTest.TryGet(out _))
                throw new InvalidDataException("Retained a withdrawn image or widget.");
        }
        finally { RustHost.NuiSpotWatch(0, 0); }

        void Draw(string name, int element, bool front)
        {
            bool open = nk_begin_titled(ctx, name, name, rect, Border) != 0;
            try
            {
                if (!open) throw new InvalidDataException("Missing stacked window.");
                var window = nk_window_find(ctx, name);
                nk_layout_row_dynamic(ctx, 100, 1);
                NuiWidgetInput.RenderStandalone(ctx, window, element, -1, false, false,
                    front ? "front"u8 : "back"u8, [], () =>
                    {
                        if (retained && !front && NuiHitTest.TryGetCurrent(out var active) && active.Window == window)
                            throw new InvalidDataException("A covered widget received the pointer.");
                        if (front) nk_image(ctx, nk_image_id(unchecked((int)owner.Atlas)));
                        else nk_label(ctx, "Background", TextLeft);
                    });
            }
            finally { nk_end(ctx); }
        }
    }

    private static void CheckCallbacks(NuklearContext owner, Action present)
    {
        var ctx = owner.Live.Context;
        const string name = "JsonWindow::nested";
        var box = new Bounds { X = 10, Y = 10, W = 280, H = 160 };
        nk_input_begin(ctx);
        nk_input_motion(ctx, 65, 65);
        nk_input_end(ctx);
        bool opened = nk_begin_titled(ctx, name, "Nested", box, Border) != 0;
        var window = nk_window_find(ctx, name);
        try
        {
            if (!opened || window == 0) throw new InvalidDataException("Nested widget missing.");
            RustHost.NuiWidgetStatus(out _, out _, out _);
            nk_layout_space_begin(ctx, Static, 125, 3);
            try
            {
                nk_layout_space_push(ctx, new Bounds { X = 0, Y = 500, W = 200, H = 50 });
                if (NuiWidgetInput.RenderStandalone(ctx, window, 1, -1, false, false, [], [],
                        () => throw new InvalidDataException("Ran clipped body.")))
                    throw new InvalidDataException("Clipped body returned success.");
                var overlap = new Bounds { X = 0, Y = 0, W = 200, H = 100 };
                nk_layout_space_push(ctx, overlap);
                NuiWidgetInput.RenderStandalone(ctx, window, 2, 3, false, false, "parent"u8, "parent_icon"u8, () =>
                {
                    Current(2, 3, "parent"u8, "parent_icon"u8);
                    Reject(owner.Dispose);
                    Reject(() => NuiWidgetInput.Flush(ctx));
                    NuiWidgetInput.RenderStandalone(ctx, window, 3, 4, true, false, "inner"u8, "icon"u8, () =>
                    {
                        Current(3, 4, "inner"u8, "icon"u8);
                        nk_label(ctx, "Nested label", TextLeft);
                    });
                    Current(2, 3, "parent"u8, "parent_icon"u8);
                });
                var failure = new InvalidDataException("Expected failed parent.");
                nk_layout_space_push(ctx, overlap);
                try
                {
                    NuiWidgetInput.RenderStandalone(ctx, window, 4, -1, false, true, [], [], () =>
                    {
                        // A later sibling at the same depth would win. The outer
                        // layout has no hit of its own, but can still fail.
                        NuiWidgetInput.RenderStandalone(ctx, window, 6, 8, false, false, "sibling"u8, [], () =>
                        {
                            Current(6, 8, "sibling"u8, []);
                            NuiWidgetInput.RenderStandalone(ctx, window, 5, -1, false, false, "discard"u8, [], () =>
                            {
                                Current(5, -1, "discard"u8, []);
                                nk_label(ctx, "Aborted", TextLeft);
                            });
                        });
                        throw failure;
                    });
                    throw new InvalidDataException("Lost managed callback exception.");
                }
                catch (InvalidDataException ex) when (ReferenceEquals(ex, failure)) { }
                RustHost.NuiWidgetStatus(out bool active, out long skipped, out long seen);
                if (!active || skipped != 1 || seen != 6 || NuiHitTest.TryGetCurrent(out _))
                    throw new InvalidDataException($"Unexpected widget activity {active} {skipped}/{seen}.");
            }
            finally { nk_layout_space_end(ctx); }
        }
        finally { nk_end(ctx); }
        present();
        Current(3, 4, "inner"u8, "icon"u8);

        // The previous frame's hit must not survive a frame in which the only
        // hovered body failed. The nested callback below must also return the
        // current capture to its parent before that parent unwinds.
        nk_input_begin(ctx);
        nk_input_motion(ctx, 65, 65);
        nk_input_end(ctx);
        opened = nk_begin_titled(ctx, name, "Nested", box, Border) != 0;
        try
        {
            if (!opened || nk_window_find(ctx, name) != window)
                throw new InvalidDataException("Lost retained callback window.");
            nk_layout_row_dynamic(ctx, 100, 1);
            var outer = new InvalidOperationException("Aborted outer body.");
            var leaf = new InvalidOperationException("Aborted leaf body.");
            try
            {
                NuiWidgetInput.RenderStandalone(ctx, window, 7, -1, false, false, "owner"u8, [], () =>
                {
                    Current(7, -1, "owner"u8, []);
                    try
                    {
                        NuiWidgetInput.RenderStandalone(ctx, window, 8, 2, false, false, "bad"u8, "bad_icon"u8, () =>
                        {
                            Current(8, 2, "bad"u8, "bad_icon"u8);
                            nk_label(ctx, "Failed child", TextLeft);
                            throw leaf;
                        });
                        throw new InvalidDataException("Lost nested exception.");
                    }
                    catch (InvalidOperationException ex) when (ReferenceEquals(ex, leaf)) { }
                    Current(7, -1, "owner"u8, []);
                    throw outer;
                });
                throw new InvalidDataException("Lost outer exception.");
            }
            catch (InvalidOperationException ex) when (ReferenceEquals(ex, outer)) { }
        }
        finally { nk_end(ctx); }
        present();
        if (NuiHitTest.TryGet(out _) || NuiHitTest.TryGetCurrent(out _) || owner.Queued != 0)
            throw new InvalidDataException("Published a failed widget or retained a stale hit.");

        void Current(nint element, int row, ReadOnlySpan<byte> token, ReadOnlySpan<byte> key)
        {
            if (!NuiHitTest.TryGetCurrent(out var h) || h.Window != window || h.Element != element ||
                h.Row != row || !h.Token().SequenceEqual(token) || !h.Image().SequenceEqual(key))
                throw new InvalidDataException($"Expected widget {element}/{row}, got {h.Element}/{h.Row}.");
        }
    }
}
