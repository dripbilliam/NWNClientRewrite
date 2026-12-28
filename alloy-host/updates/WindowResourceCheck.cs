using System.Text;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Hotkeys;
using CX.Services.Nui;
using CX.Services.NuiItems;
using CX.Ui;
using NWNAnalog.AlloyHost;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.Upgrade;

// GodotNui6 creates the child inline and its grandchild by resource name.
// Both windows share one queue and CX's published pointer target.
internal static class WindowResourceCheck
{
    internal static void Run(ExtenderLog log, Action present, SessionCatalog catalog,
        Func<uint, bool> disclosed, Func<NuiItemIcons.ILookInput> looks)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_CHECK_CHILD") is not { Length: > 0 } path) return;
        if (!GuiPass.Screen(out int width, out int height)) throw new InvalidDataException("No NUI surface.");
        var frames = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(
            Path.Combine(Path.GetDirectoryName(path)!, "session.json")))!;
        var windows = UiHost.Windows.ToArray();
        var sent = new List<(byte Minor, string Body)>();
        HotkeyServerLinkService.StartStandalone(log, (minor, body) => sent.Add((minor, body)));
        try
        {
            using var icons = new PlayerItemIcons([]);
            using var session = new ServerNuiSession(log, reference =>
                reference == 42 && Environment.GetEnvironmentVariable("NWNANALOG_NUI_TLK_42") is { Length: > 0 } label
                    ? label : throw new InvalidDataException($"Missing installed NUI text {reference}."),
                disclosed, looks, NuiItemIcons.LoadStandalone, null);
            var item = new HoverItemCheck();
            session.StartHeld(log, item.Subject, item.Item);
            LoginCheck.Nui(path);
            nint ctx = session.Owner.Live.Context;
            void Receive(int i) => session.Receive(Encoding.UTF8.GetBytes(frames[i]));
            void Frame(bool visible = true)
            {
                long previous = NuiFlush.StandaloneFrames;
                session.Update(catalog);
                session.QueueWindows(width, height, visible);
                present();
                if (session.Owner.Queued != 0 || NuiFlush.StandaloneFrames != previous + 1)
                    throw new InvalidDataException("JUI submission lost the server queue.");
            }
            void Expect(int token, long serial, string type, string element = "_window_")
            {
                string raw = session.Next() ?? throw new InvalidDataException($"Missing {token}/{serial} {type}.");
                using var json = JsonDocument.Parse(raw);
                var msg = json.RootElement;
                var ev = msg.GetProperty("events").EnumerateArray().Single();
                if (msg.GetProperty("token").GetInt32() != token || msg.GetProperty("serial").GetInt64() != serial ||
                    msg.GetProperty("binds").GetArrayLength() != 0 || ev.GetProperty("index").GetInt32() != -1 ||
                    ev.GetProperty("type").GetString() != type || ev.GetProperty("element").GetString() != element)
                    throw new InvalidDataException("Unexpected NUI event " + raw);
            }
            void Clean(int cancellations)
            {
                if (session.Next() is { } extra) throw new InvalidDataException("Stale server event " + extra);
                if (sent.Count != cancellations || sent.Any(e => e != (ServerPolicy.EventMinor, "drop;third;")) ||
                    ItemDragService.Dragging)
                    throw new InvalidDataException($"Expected {cancellations} cancelled drops, got {string.Join(',', sent)}.");
            }

            // Preserve the authored extents, positioning the retained windows
            // separately on the smaller secondary monitor test surface.
            void Place(ServerNuiBody body, bool bottom)
            {
                var geometry = body.Document.Layout.GetProperty("geometry");
                float w = geometry.GetProperty("w").GetSingle(), h = geometry.GetProperty("h").GetSingle();
                string name = "JsonWindow::" + body.Document.Id;
                if (nk_window_find(ctx, name) == 0) throw new InvalidDataException("No window " + name);
                nk_window_set_bounds(ctx, name, new Bounds { X = (width - w) / 2, Y = bottom ? height - h : 0, W = w, H = h });
            }
            (int X, int Y, nint Element) Target(ServerNuiBody body)
            {
                Bounds box = default;
                body.InspectWidget = (id, row, b) => { if (id == "third" && row == -1) box = b; };
                Place(body, false);
                Frame();
                int x = (int)(box.X + box.W / 2), y = (int)(box.Y + box.H / 2);
                if (box.W <= 0 || box.H <= 0 || !session.Pointer(x, y, -2, false, 0))
                    throw new InvalidDataException($"Missing child hit at {x},{y}.");
                NuiHitTest.WatchTopWindow();
                Frame();
                if (!NuiHitTest.TryGet(out var hit) || hit.Element == 0 || !hit.Token().SequenceEqual("third"u8) ||
                    !hit.Contains(x, y)) throw new InvalidDataException("Missing CX drag source.");
                return (x, y, hit.Element);
            }
            void Drag(int x, int y)
            {
                if (!session.Pointer(x, y, Left, true, 0)) throw new InvalidDataException("Press refused.");
                Frame();
                if (nk_input_is_mouse_down(nwn_nui_input(ctx), Left) == 0 ||
                    !session.Pointer(x + 12, y, -2, false, 0) || !ItemDragService.Dragging)
                    throw new InvalidDataException("CX did not acquire the live drag.");
            }

            Receive(0);
            Frame();
            Expect(11, 1, "open");
            var child = session.Find(11) ?? throw new InvalidDataException("Missing child document.");
            var first = Target(child);
            if (!HotkeyServerLinkService.ReceiveStandalone("P6Gdrag.third=1\nheld.pick.third=is_light"u8) ||
                !ItemDragPolicy.Draggable("third")) throw new InvalidDataException("CX refused the drag policy.");
            Drag(first.X, first.Y);
            Receive(1);
            session.Update(null);
            if (session.Pending != 1 || session.Count != 1 || session.Resources != 0 ||
                !ItemDragService.Dragging || catalog.StorageKind("godot_nui_jui", 2083) != 3)
                throw new InvalidDataException("JUI opened without its module catalog or lost the source.");
            session.Drain(catalog);
            var grand = session.Find(12) ?? throw new InvalidDataException("Missing resource-backed NUI.");
            if (session.Count != 2 || session.Resources != 1 || grand.Document.Id != "grandchild" ||
                grand.Document.Layout.GetProperty("title").GetString() != "Resource-backed grandchild" ||
                !ItemDragService.Dragging || sent.Count != 0)
                throw new InvalidDataException("Opening an unrelated JUI lost the drag.");
            Frame();
            Place(grand, true);
            if (!ItemDragService.Dragging) throw new InvalidDataException("JUI submission lost the drag.");
            Receive(2);
            Receive(3);
            Receive(2);
            session.Drain(catalog);
            var replacement = session.Find(11) ?? throw new InvalidDataException("Delayed destroy removed the new child.");
            if (replacement.Document.Serial != 3 || session.Count != 2 || session.Resources != 1 ||
                nk_input_is_mouse_down(nwn_nui_input(ctx), Left) != 0)
                throw new InvalidDataException("A press survived token reuse.");
            session.Pointer(first.X, first.Y, Left, false, 0);
            Expect(12, 2, "open");
            Clean(1);
            Frame();
            Expect(11, 3, "open");
            var next = Target(replacement);
            if (first.Element == next.Element) throw new InvalidDataException("Reused the old child's element.");
            Drag(next.X, next.Y);
            Expect(11, 3, "click", "third");
            if (UiHost.WindowEscape.HasValue || session.DragEscape(0, true, false, false) ||
                session.DragEscape(0, false, true, false) || !ItemDragService.Dragging ||
                !session.DragEscape(0, false, false, false) || session.DragEscape(0, false, false, false))
                throw new InvalidDataException("CX drag Escape lost priority or repeated.");
            session.Pointer(next.X, next.Y, Left, false, 0);
            Frame();
            Clean(2);
            Console.WriteLine("CX JUI module=GodotNui6 resources=1 drag=retained replacement=cancelled escape=once drops=2");

            if (!HotkeyServerLinkService.ReceiveStandalone("P6Gdrag.third=\nheld.pick.third="u8) ||
                ItemDragPolicy.Draggable("third")) throw new InvalidDataException("CX retained the drag declaration.");
            session.Pointer(next.X, next.Y, Left, true, 0);
            session.Pointer(next.X, next.Y, Left, false, 0);
            session.Pointer(1, 1, -2, false, 0);
            Frame();
            Frame();
            Frame();
            Expect(11, 3, "click", "third");
            Clean(2);
            if (NuiHitTest.TryGet(out var stale) && stale.Token().SequenceEqual("third"u8))
                throw new InvalidDataException("Hover stayed at the queued press.");
            Frame(visible: false);
            if (session.Covers(next.X, next.Y) || NuiHitTest.TryGet(out _) || session.EscapeContext != 0)
                throw new InvalidDataException("Suspended server input survived.");
            Frame();
            if (!session.Covers(next.X, next.Y) || session.EscapeContext != ctx)
                throw new InvalidDataException("Server windows did not resume.");
            Clean(2);
            nk_window_close(ctx, "JsonWindow::grandchild");
            Frame();
            Expect(12, 2, "close");
            if (session.Count != 1 || session.Find(12) != null) throw new InvalidDataException("Local close retained JUI.");
            session.Pointer(next.X, next.Y, Left, true, 0);
            Frame();
            if (nk_input_is_mouse_down(nwn_nui_input(ctx), Left) != 0)
                throw new InvalidDataException("Old hit survived the close.");
            Clean(2);
            Receive(4);
            Receive(5);
            Frame();
            Clean(2);
            if (session.Count != 0 || session.Pending != 0 || session.Resources != 1 ||
                session.Covers(next.X, next.Y) || NuiHitTest.TryGetCurrent(out _))
                throw new InvalidDataException("Retired server UI retained input.");

            // The server can send the root, initial binds and a replacement
            // while the client waits for the next area's catalog.
            session.ReleaseArea();
            int applied = session.Applied;
            if (session.PollBindDiagnostics(true) != 0) throw new InvalidDataException("Inherited bind diagnostics.");
            Receive(6);
            Receive(7);
            Receive(8);
            session.Update(null);
            if (session.Pending != 3 || session.Applied != applied || session.Count != 0 || session.Next() != null)
                throw new InvalidDataException("The outgoing area admitted incoming NUI.");
            session.Update(catalog);
            var root = session.Find(13) ?? throw new InvalidDataException("Missing root after admission.");
            Expect(13, 4, "open");
            using var initial = JsonDocument.Parse(frames[7]);
            var binds = initial.RootElement.GetProperty("updates");
            if (binds.GetArrayLength() != 17 || binds.EnumerateArray().Any(update =>
                    !root.Document.HasDeclaredBind(update.GetProperty("bind").GetString()!)) ||
                session.Pending != 0 || session.Applied != applied + 3 ||
                root.Document.ReadBinding("names").GetArrayLength() != 2000 ||
                session.PollBindDiagnostics(true) != 0 || session.PollBindDiagnostics(false) != 0)
                throw new InvalidDataException("Missing or misidentified root bindings.");
            Receive(9);
            Frame();
            var toolbar = session.Find(14) ?? throw new InvalidDataException("No server toolbar.");
            Expect(14, 5, "open");
            Place(toolbar, true);
            Frame();
            if (root.HeldImages != 1 || toolbar.HeldImages != 1)
                throw new InvalidDataException($"Server artwork missing before area release {root.HeldImages}/{toolbar.HeldImages}.");
            session.ReleaseArea();
            session.Update(null);
            if (session.Count != 2 || root.HeldImages != 0 || toolbar.HeldImages != 0 || session.EscapeContext != 0)
                throw new InvalidDataException("Area release lost documents or retained artwork and input.");
            Frame();
            if (root.HeldImages != 1 || toolbar.HeldImages != 1)
                throw new InvalidDataException($"Server artwork missing after area release {root.HeldImages}/{toolbar.HeldImages}.");
            Receive(10);
            Frame();
            if (session.Count != 1 || toolbar.HeldImages != 0 || root.HeldImages != 1)
                throw new InvalidDataException("Toolbar release disturbed the root.");
            Receive(11);
            Frame();
            if (session.Count != 0 || root.HeldImages != 0) throw new InvalidDataException("Root retained its images.");
            Clean(2);
            Console.WriteLine("CX JUI deferred=3 bindings=17 unknown=0 artwork=2->0->2 toolbar=retired root=retired");
            ServerNuiDiagnosticsCheck.Run(session, catalog, (token, serial) => Expect(token, serial, "open"));

            // A missing JUI is a session failure. It cannot open a default
            // document or deliver a delayed callback from the previous owner.
            applied = session.Applied;
            session.Receive(JsonSerializer.SerializeToUtf8Bytes(new
            {
                kind = "nui-create", major = 55, minor = 1, token = 12, nativeSerial = 5003,
                id = "grandchild", format = 0, resref = "nwn_missing_jui"
            }));
            try
            {
                session.Update(catalog);
                throw new InvalidDataException("Accepted missing JUI.");
            }
            catch (InvalidDataException e) when (e.Message == "Missing server JUI resource.") { }
            if (session.Count != 0 || session.Applied != applied || session.Resources != 1)
                throw new InvalidDataException("Invalid resource counted as admitted.");
            Clean(2);
            Console.WriteLine("CX JUI missing=refused events=0");
        }
        finally { HotkeyServerLinkService.StopStandalone(); }
        if (sent.Count != 2 || ServerPolicy.Send != null || ItemDragService.Dragging ||
            NuiHitTest.Armed || NuiFlush.StandaloneLive || !windows.SequenceEqual(UiHost.Windows))
            throw new InvalidDataException("Server JUI ownership escaped teardown.");
        Console.WriteLine("CX JUI click=once hidden=quiet resume=live close=local stale=refused detached=true");
    }
}
