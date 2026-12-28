using System.Text;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.Upgrade;

// Exercise the real local settings transaction's payloads and the actual
// server connection queue. A view switch must never replace CX's recorder.
internal static class WindowConfigCheck
{
    internal static float Run(ExtenderLog log, Action present, SessionCatalog catalog, Func<uint, bool> disclosed,
        Func<NuiItemIcons.ILookInput> looks)
    {
        string? path = Environment.GetEnvironmentVariable("NWNANALOG_CHECK_CHILD");
        if (string.IsNullOrEmpty(path)) return 0;
        string dir = Path.GetDirectoryName(path)!;
        string[] frames = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(Path.Combine(dir, "session.json")))!;
        string[] data = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(Path.Combine(dir, "config.json")))!;
        if (!GuiPass.Screen(out int width, out int height) || data is not
            [var options, var debug, var licences, var selection, var pregame, var gameplay, var shiny])
            throw new InvalidDataException("Missing Game Options inputs.");
        var waterEdits = new List<JsonElement[]>();
        var before = CX.Ui.UiHost.Windows.ToArray();
        var listener = NuiKnobs.Enabled.Changed;
        using var settings = JsonDocument.Parse(options);
        using var selected = JsonDocument.Parse(selection);
        int fields = settings.RootElement.GetProperty("fields").GetArrayLength();
        var notices = selected.RootElement.GetProperty("licences");
        int count = notices.GetProperty("names").GetArrayLength();
        if (fields < 1 || count < 1 || notices.GetProperty("selected").GetInt32() != 0 ||
            string.IsNullOrEmpty(notices.GetProperty("body").GetString()))
            throw new InvalidDataException("Empty installed settings or notice.");

        using (var menu = new ConfigSession(1, log, new(null)))
        {
            if (menu.PreMainView != 1 || menu.Connection != -1) throw new InvalidDataException("Invalid menu owner.");
            Exercise(menu, 1, null);
        }
        Detached();
        Console.WriteLine($"CX config pregame fields={fields} notices={count} edit=local cover=clean detached=true");

        float menuPx;
        using (var publisher = new PlayerItemIcons([]))
        using (var server = new ServerNuiSession(log, reference =>
            reference == 42 && Environment.GetEnvironmentVariable("NWNANALOG_NUI_TLK_42") is { Length: > 0 } label
                ? label : throw new InvalidDataException($"Missing installed NUI text {reference}."),
            disclosed, looks, NuiItemIcons.LoadStandalone, null))
        {
            var itemInputs = new HoverItemCheck();
            server.StartHeld(log, itemInputs.Subject, itemInputs.Item);
            nint ctx = server.Owner.Live.Context;
            uint atlas = server.Owner.Atlas;
            var feedback = NuiHapticsService.ReadFeedback();
            var windows = CX.Ui.UiHost.Windows.ToArray();
            var active = NuiKnobs.Enabled.Changed;
            void Receive(int index) => server.Receive(Encoding.UTF8.GetBytes(frames[index]));
            void Submit()
            {
                server.Update(catalog);
                long commands = NuiFlush.StandaloneCommands;
                server.QueueWindows(width, height);
                present();
                if (server.Owner.Queued != 0 || server.EscapeContext != ctx || NuiFlush.StandaloneCommands <= commands)
                    throw new InvalidDataException("Missing server window submission.");
            }
            void Event(long serial, string type, int token = 11)
            {
                using var packet = JsonDocument.Parse(server.Next() ?? throw new InvalidDataException("Missing " + type));
                var msg = packet.RootElement;
                var item = msg.GetProperty("events").EnumerateArray().Single();
                if (msg.GetProperty("serial").GetInt64() != serial || msg.GetProperty("token").GetInt32() != token ||
                    item.GetProperty("type").GetString() != type || server.Next() != null ||
                    item.GetProperty("element").GetString() != (type == "click" ? "third" : "_window_"))
                    throw new InvalidDataException("Unexpected child lifetime or outbound click.");
            }
            (int X, int Y) Locate(long serial)
            {
                var body = server.Find(11) ?? throw new InvalidDataException("Missing installed child.");
                Bounds box = default;
                body.InspectWidget = (name, row, b) => { if (name == "third" && row == -1) box = b; };
                if (body.Document.Serial != serial) throw new InvalidDataException("Wrong child lifetime.");
                Submit();
                if (server.Next() != null) throw new InvalidDataException("Server input replayed on submission.");
                using var create = JsonDocument.Parse(frames[0]);
                var geometry = create.RootElement.GetProperty("layout").GetProperty("geometry");
                float w = geometry.GetProperty("w").GetSingle(), h = geometry.GetProperty("h").GetSingle();
                nk_window_set_bounds(ctx, "JsonWindow::child",
                    new Bounds { X = (width - w) / 2, Y = (height - h) / 2, W = w, H = h });
                Submit();
                int x = (int)(box.X + box.W / 2), y = (int)(box.Y + box.H / 2);
                if (box.W <= 0 || box.H <= 0 || !server.Pointer(x, y, -2, false, 0))
                    throw new InvalidDataException("Missing server pointer target.");
                NuiHitTest.WatchTopWindow();
                Submit();
                if (!NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8) ||
                    !server.Pointer(x, y, Left, true, 0))
                    throw new InvalidDataException("Missing CX press on the installed server window.");
                return (x, y);
            }

            Receive(0);
            server.Update(catalog);
            Event(1, "open");
            var old = Locate(1);
            // The first visible server frame asks for the menu font even
            // without an open popup. CX can reuse its glyphs after release.
            menuPx = CX.Services.NuiItems.ItemMenuService.FaceObservation.Asked;
            if (menuPx <= 0 || !CX.Ui.TextRig.MenuFaceHeld)
                throw new InvalidDataException("Missing first CX skin font request.");
            if (CX.Ui.UiHost.Windows.Except(windows).Count() != 3)
                throw new InvalidDataException("Missing held, card or item menu window.");
            int prior = server.Submitted;
            using (var local = new ConfigSession(0L, server, new(null)))
            {
                if (CX.Ui.TextRig.MenuFaceHeld || !windows.SequenceEqual(CX.Ui.UiHost.Windows) || local.Context != ctx || local.PreMainView != 0 || local.Connection != 0 ||
                    server.EscapeContext != 0 || server.Covers(old.X, old.Y) || server.Editing ||
                    server.Pointer(old.X, old.Y, Left, false, 0) || server.Key(0, true, 'a', 0) ||
                    NuiHapticsService.ReadFeedback().Held)
                    throw new InvalidDataException("The server retained local input.");
                Reject(() => server.QueueWindows(width, height));
                Reject(server.LendToConfig);
                Exercise(local, 2, () =>
                {
                    Receive(2);
                    Receive(3);
                    server.Update(catalog);
                    // OnOpened requests the initial server binds even while
                    // the local window has exclusive use of the recorder.
                    Event(3, "open");
                    if (server.Find(11)?.Document.Serial != 3 || server.Count != 1 ||
                        server.Submitted != prior || server.Pending != 0)
                        throw new InvalidDataException("Server update lost or submitted while lent.");
                });
            }
            if (server.Owner.Live.Context != ctx || server.Owner.Atlas != atlas || !VkTextures.Resident(atlas) ||
                !NuiFlush.OwnsStandalone(ctx) || !NuiHitTest.Armed || NuiKnobs.Enabled.Changed != active ||
                !windows.SequenceEqual(CX.Ui.UiHost.Windows) || NuiHapticsService.ReadFeedback().Press != feedback.Press ||
                server.Owner.Queued != 0 || server.Next() != null || server.EscapeContext != 0)
                throw new InvalidDataException("The live NUI services changed on return.");
            var next = Locate(3);
            if (CX.Ui.UiHost.Windows.Except(windows).Count() != 3)
                throw new InvalidDataException("Missing resumed server services.");
            Submit();
            server.Pointer(next.X, next.Y, Left, false, 0);
            Submit();
            Event(3, "click");
            Receive(5);
            server.Update(catalog);
            server.QueueWindows(width, height);
            present();
            if (server.Next() != null || server.Count != 0 || server.EscapeContext != 0 || NuiHitTest.TryGetCurrent(out _))
                throw new InvalidDataException("Replaced server input survived withdrawal.");

            // Suspend a focused editor without replacing its document. The
            // window cannot take keys until its next submitted native frame.
            Receive(6);
            server.Update(catalog);
            Event(4, "open", 13);
            Receive(7);
            var root = server.Find(13) ?? throw new InvalidDataException("Missing editor document.");
            Bounds edit = default;
            root.InspectWidget = (name, row, box) => { if (name == "edit" && row == -1) edit = box; };
            Submit();
            int ex = (int)(edit.X + edit.W / 2), ey = (int)(edit.Y + edit.H / 2);
            if (edit.W <= 0 || edit.H <= 0 || !server.Pointer(ex, ey, -2, false, 0))
                throw new InvalidDataException($"Missing editor at {ex},{ey} extent={edit.W}x{edit.H}.");
            Submit();
            foreach (bool down in new[] { true, false })
            {
                if (!server.Pointer(ex, ey, Left, down, 0)) throw new InvalidDataException("Editor lost its hit.");
                Submit();
            }
            // The edit publishes focus when activated and click on release.
            // The same document can also publish the visible list range.
            var events = new List<string>();
            while (server.Next() is { } message)
            {
                using var packet = JsonDocument.Parse(message);
                var row = packet.RootElement;
                var ev = row.GetProperty("events").EnumerateArray().Single();
                string identity = ev.GetProperty("type").GetString() + "/" + ev.GetProperty("element").GetString();
                if (row.GetProperty("token").GetInt32() != 13 || row.GetProperty("serial").GetInt64() != 4)
                    throw new InvalidDataException("Foreign editor event " + identity);
                if (identity != "range/rows") events.Add(identity);
            }
            if (!events.SequenceEqual(["focus/edit", "click/edit"]))
                throw new InvalidDataException("Unexpected server editor events " + string.Join(',', events));
            var name = root.Document.ReadBinding("name").GetString();
            if (!server.Editing || string.IsNullOrEmpty(name)) throw new InvalidDataException("Editor did not activate.");
            using (var local = new ConfigSession(0L, server, new(null)))
            {
                local.Window.Accept(ctx, 3, options);
                local.Queue(width, height, false);
                present();
                if (server.Editing || server.Key(0, true, 'x', 0) || nk_window_find(ctx, "JsonWindow::root") != 0)
                    throw new InvalidDataException("Covered server editor remained active.");
            }
            bool editing = server.Editing, accepted = server.Key(0, true, 'x', 0);
            Submit();
            if (editing || accepted || server.Editing || root.Document.ReadBinding("name").GetString() != name)
                throw new InvalidDataException($"Hidden editor editing={editing} accepted={accepted} resumed={server.Editing}.");
            if (server.Next() is { } unexpected)
                throw new InvalidDataException("Unexpected editor event after return " + unexpected);
            Receive(11);
            server.Update(catalog);
            if (server.Count != 0 || server.Next() != null) throw new InvalidDataException("Editor survived withdrawal.");
            Console.WriteLine("CX config server editor=focused covered=quiet before-resume=quiet binding=unchanged");
        }
        Detached();
        Console.WriteLine("CX config loan=shared server=1->3 edit=preserved stale=refused click=1 detached=true");

        if (waterEdits.Count != 2) throw new InvalidDataException("Missing window edits.");
        File.WriteAllBytes(Path.Combine(dir, "water-edits.json"), JsonSerializer.SerializeToUtf8Bytes(waterEdits));
        return menuPx;

        void Detached()
        {
            if (NuiFlush.StandaloneLive || NuiHapticsService.FeedbackOwner != 0 || NuiHitTest.Armed ||
                NuiHitTest.TryGetCurrent(out _) || NuiKnobs.Enabled.Changed != listener ||
                !before.SequenceEqual(CX.Ui.UiHost.Windows))
                throw new InvalidDataException("Local or server context did not detach.");
        }

        void Exercise(ConfigSession session, int view, Action? duringPress)
        {
            const string field = "log_debug_nui";
            var window = session.Window;
            nint ctx = session.Context;
            void Draw(bool covered = false)
            {
                long start = NuiFlush.StandaloneFrames, commands = NuiFlush.StandaloneCommands;
                session.Queue(width, height, covered);
                present();
                if (!NuiFlush.OwnsStandalone(ctx) || NuiHapticsService.FeedbackOwner != ctx ||
                    NuiFlush.StandaloneFrames != start + 1 || (NuiFlush.StandaloneCommands > commands) == covered ||
                    ((window.Flags & 1) != 0) == covered || NuiHitTest.TryGetCurrent(out _) || NuiHitTest.TryGet(out _))
                    throw new InvalidDataException($"Local queue failed view={view} covered={covered} flags={window.Flags} " +
                        $"commands={NuiFlush.StandaloneCommands - commands} frames={NuiFlush.StandaloneFrames - start}.");
            }
            void Click(string id, Action? pending = null)
            {
                var b = window.BoundsFor(id);
                int x = (int)(b.X + b.W / 2), y = (int)(b.Y + b.H / 2);
                if (b.W <= 0 || b.H <= 0 || !window.Pointer(ctx, x, y, Left, true, 0) || (window.Flags & 4) == 0)
                    throw new InvalidDataException($"No local press {id} at {x},{y}.");
                if (pending != null)
                {
                    Draw();
                    if (nk_input_is_mouse_down(nwn_nui_input(ctx), Left) == 0)
                        throw new InvalidDataException("Local press did not reach Nuklear.");
                    pending();
                    if (nk_input_is_mouse_down(nwn_nui_input(ctx), Left) == 0)
                        throw new InvalidDataException("Server replacement revoked the local press.");
                }
                if (!window.Pointer(ctx, x, y, Left, false, 0)) throw new InvalidDataException("Lost release " + id);
                var hover = window.BoundsFor("@clear");
                if (id == "@search") window.Pointer(ctx, (int)hover.X + 2, (int)hover.Y + 2, -2, false, 0);
                Draw();
                Draw();
                Draw();
            }
            JsonElement Expect(string id, string value)
            {
                using var packet = JsonDocument.Parse(window.Next() ?? throw new InvalidDataException("Missing " + id));
                if (packet.RootElement.GetProperty("id").GetString() != id ||
                    packet.RootElement.GetProperty("value").GetRawText() != value || window.Next() != null)
                    throw new InvalidDataException("Unexpected Game Options change " + id);
                return packet.RootElement.Clone();
            }

            window.Accept(ctx, view, options);
            Draw();
            Reject(() => window.Accept(ctx, view + 1, debug));
            Search(field + "x", duringPress);
            const int backspace = 6; // NK_KEY_BACKSPACE
            if (window.BoundsFor(field).W > 0 || !window.Key(ctx, backspace, true, 0, 0))
                throw new InvalidDataException("Search did not hide the unmatched setting.");
            Draw();
            window.Key(ctx, backspace, false, 0, 0);
            Click(field);
            Expect(field, "true");
            window.Accept(ctx, view, debug);
            Draw();
            Click(field);
            Expect(field, "false");
            var reset = window.BoundsFor("@reset/" + field);
            if (reset.W <= 0 || !window.Pointer(ctx, (int)reset.X + 1, (int)reset.Y + 1, Left, true, 0))
                throw new InvalidDataException("Missing local reset.");
            Draw(covered: true);
            if (window.Pointer(ctx, (int)reset.X + 1, (int)reset.Y + 1, Left, false, 0) || window.Next() != null)
                throw new InvalidDataException("Covered settings retained a reset.");
            window.Accept(ctx, view, licences);
            Draw();
            Click("@notice/0");
            Expect("@notice", "0");
            window.Accept(ctx, view, selection);
            Draw();
            Click("@back");
            Expect("@back", "null");
            window.Accept(ctx, view, options);
            Draw();
            if (session.Connection < 0) Toggle("show_pregenerated", pregame, "false");
            else Toggle("client/block_gameplay_input_in_options", gameplay, "false");
            Toggle("stock_shiny_water", shiny, "true");
            // Leave the second preview changed until Cancel. Both owners must
            // return the actual NUI events, in order, to the settings draft.
            Click("stock_shiny_water");
            var preview = Expect("stock_shiny_water", "true");
            window.Accept(ctx, view, shiny);
            Draw();
            Click("@cancel");
            waterEdits.Add([preview, Expect("@cancel", "null")]);

            void Search(string id, Action? pending = null)
            {
                Click("@search", pending);
                foreach (var chunk in id.Chunk(8))
                {
                    foreach (char ch in chunk)
                        if (!window.Key(ctx, 0, true, ch, 0) || !window.Key(ctx, 0, false, 0, 0))
                            throw new InvalidDataException("Missing search input for " + id);
                    Draw();
                }
            }

            void Toggle(string id, string changed, string expected)
            {
                Click("@clear");
                Search(id);
                Click(id);
                Expect(id, expected);
                window.Accept(ctx, view, changed);
                Draw();
                Click(id);
                Expect(id, expected == "true" ? "false" : "true");
                window.Accept(ctx, view, options);
                Draw();
            }
        }
    }

    private static void Reject(Action invalid)
    {
        try { invalid(); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Invalid local NUI operation succeeded.");
    }
}
