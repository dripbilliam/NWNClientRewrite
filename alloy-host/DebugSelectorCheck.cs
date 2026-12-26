using System.Text.Json;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class DebugSelector
{
    // No audio, credentials or server actions. Drive the live Nuklear widgets
    // and inspect the exact messages before the client consumes them.
    internal static void Check() => Check(Enumerable.Range(1, 13).Select(i => (uint)i).ToArray());

    internal static void Check(uint[] codes)
    {
        if (codes.Length != 13) throw new InvalidDataException("Missing debug window keys.");
        const long playback = -9007199254740993L;
        string Input(long token, int actor = 0, bool granted = false) => JsonSerializer.Serialize(new {
            x = 10, y = 10, resman = false, dm = false, sound = false,
            source = 1, maxGain = 100,
            metrics = new[] { new { label = "Cache Hits", value = "0" } },
            sources = new[] { new { priority = 1, name = "Installed", entries = 12 } },
            streams = new[] { new { slot = 0, playback = token, name = "Stream", loop = false,
                fading = false, gain = 50, position = 5, length = 10 } },
            scope = actor == 0 ? Array.Empty<object>() : new object[] { 1, 2, 3, actor, granted }, keys = codes
        });
        NuklearContext.CheckLocalInput((ctx, finish) =>
        {
            var panel = new DebugSelector();
            bool shared = false;
            int otherClicks = 0;
            Bounds other = default;
            void Frame()
            {
                panel.BeginFrame(ctx, shared);
                nk_input_end(ctx);
                try
                {
                    if (shared)
                    {
                        var rect = new Bounds { X = 10, Y = 10, W = 720, H = 112 };
                        bool visible = nk_begin_titled(ctx, "JsonWindow::other", "Other", rect, Border | Title) != 0;
                        try
                        {
                            if (!visible) throw new InvalidOperationException("Local window hid a sibling.");
                            nk_layout_row_dynamic(ctx, 40, 1);
                            other = nk_widget_bounds(ctx);
                            otherClicks += nk_button_label(ctx, "Sibling");
                        }
                        finally { nk_end(ctx); }
                    }
                    panel.Draw(ctx, 800, 600);
                }
                finally { nk_input_begin(ctx); }
                finish(true);
            }
            (int X, int Y) Point(string id)
            {
                if (!panel.Widgets.TryGetValue(id, out var b) || b.W <= 0 || b.H <= 0)
                    throw new InvalidOperationException($"Missing debug widget {id}.");
                return ((int)(b.X + b.W / 2), (int)(b.Y + b.H / 2));
            }
            void Edge(int x, int y, bool down)
            {
                if (!panel.Pointer(x, y, Left, down, 0))
                    throw new InvalidOperationException("Debug selector lost a pointer edge.");
                Frame();
            }
            void Click(string id)
            {
                var (x, y) = Point(id);
                Edge(x, y, true);
                Edge(x, y, false);
            }
            void Quiet()
            {
                if (panel.Next() != null) throw new InvalidOperationException("Unexpected debug action.");
            }
            JsonElement Event(string kind)
            {
                using var message = JsonDocument.Parse(panel.Next() ??
                    throw new InvalidOperationException($"Missing debug {kind} event."));
                if (message.RootElement.GetProperty("kind").GetString() != kind)
                    throw new InvalidOperationException($"Expected debug {kind} event.");
                Quiet();
                return message.RootElement.Clone();
            }
            void Toggle(string widget, string field, bool expected)
            {
                Click(widget);
                if (Event("layout").GetProperty(field).GetBoolean() != expected)
                    throw new InvalidOperationException($"Debug selector lost {widget} state.");
            }
            JsonElement AudioEvent(string command, long token)
            {
                var e = Event("stream");
                if (e.GetProperty("command").GetString() != command || e.GetProperty("source").GetInt64() != 1 ||
                    e.GetProperty("slot").GetInt32() != 0 ||
                    e.GetProperty("playback").GetString() != token.ToString(System.Globalization.CultureInfo.InvariantCulture))
                    throw new InvalidOperationException($"Debug selector lost {command} identity.");
                return e;
            }
            (int X, int Y) Drag()
            {
                var (x, y) = Point("seek:0"); // Playback is at the midpoint.
                Edge(x, y, true);
                x += (int)(panel.Widgets["seek:0"].W / 4);
                if (!panel.Pointer(x, y, -2, false, 0)) throw new InvalidOperationException("Lost seek motion.");
                Frame();
                Quiet();
                return (x, y);
            }

            nk_input_begin(ctx);
            panel.Sync(Input(playback));
            Frame();
            Quiet();
            Toggle("ResMan", "resman", true);
            Click("cache");
            Click("source:0");
            Quiet();
            Toggle("close:ResMan", "resman", false);
            Click("DM");
            panel.Pointer(0, 0, -3, false, 0);
            if (!Event("layout").GetProperty("dm").GetBoolean())
                throw new InvalidOperationException("Lost local layout on focus change.");
            panel.Sync(Input(playback, 9));
            Frame();
            Click("password");
            if (!panel.Editing || !panel.Key('A', 'a', 0, "") || !panel.Key((int)codes[12], 0, 2, "b") ||
                panel._password.Text != "ab") throw new InvalidOperationException("Local editor did not receive its input.");
            panel.Key((int)codes[9], 0, 2, "");
            if (!panel._password.HasSelection) throw new InvalidOperationException("Private field did not select all.");
            panel.Key((int)codes[3], 0, 0, "");
            if (panel._password.Length != 0) throw new InvalidOperationException("Private field retained a deletion.");
            panel.Key('A', 'a', 0, "");
            panel.Key((int)codes[0], 0, 0, "");
            if (panel.Editing || panel._password.Length != 0) throw new InvalidOperationException("Escape retained local input.");
            Click("password");
            panel.Key('A', 'a', 0, "");
            var action = Point("dm-action");
            Edge(action.X, action.Y, true);
            Quiet();
            panel.Sync(Input(playback, 10));
            Frame();
            panel.Pointer(action.X, action.Y, Left, false, 0);
            Frame();
            Quiet();
            if (panel.Editing || panel._password.Length != 0)
                throw new InvalidOperationException("New actor inherited local input.");
            Click("password");
            panel.Key('B', 'b', 0, "");
            panel.Key((int)codes[1], 0, 0, "");
            // The user can leave and return to the application between
            // accepting Enter and the client reading its outbound events.
            panel.Pointer(0, 0, -3, false, 0);
            if (panel.Next() != null) throw new InvalidOperationException("Focus loss kept a pending DM action.");
            Frame();
            Click("password");
            panel.Key('B', 'b', 0, "");
            panel.Key((int)codes[1], 0, 0, "");
            var local = Event("dm");
            if (local.GetProperty("scope")[3].GetInt32() != 10 || local.GetProperty("password").GetString() != "b" ||
                panel.Editing || panel._password.Length != 0)
                throw new InvalidOperationException("Local submission lifetime failed.");
            Click("password");
            panel.Key('C', 'c', 0, "");
            Click("dm-action");
            if (Event("dm").GetProperty("password").GetString() != "c" || panel.Editing)
                throw new InvalidOperationException("Local confirmation failed.");
            panel.Sync(Input(playback, 10, true));
            Frame();
            if (panel.Widgets.ContainsKey("password")) throw new InvalidOperationException("Granted editor still accepts input.");
            Click("dm-action");
            if (Event("dm").TryGetProperty("password", out _)) throw new InvalidOperationException("Logout included input.");
            Toggle("close:DM", "dm", false);
            panel.Sync(Input(playback));
            Toggle("Sound", "sound", true);
            Click("stream:0");
            Click("pause:0");
            panel.Pointer(0, 0, -3, false, 0);
            if (panel.Next() != null) throw new InvalidOperationException("Focus loss kept a pending audio action.");
            Frame();
            Click("pause:0");
            AudioEvent("pause_toggle", playback);
            Click("loop:0");
            if (!AudioEvent("loop", playback).GetProperty("value").GetBoolean())
                throw new InvalidOperationException("Missing debug Loop action.");

            var seek = Drag();
            Edge(seek.X, seek.Y, false);
            if (AudioEvent("seek", playback).GetProperty("value").GetSingle() is <= 5 or > 10)
                throw new InvalidOperationException("Debug seek did not use playback seconds.");
            seek = Drag();
            panel.Pointer(seek.X, seek.Y, -3, false, 0);
            Frame();
            Quiet();
            var reset = Point("reset:0");
            if (!panel.Pointer(reset.X, reset.Y, Left, true, 0))
                throw new InvalidOperationException("Missing pending debug reset.");
            panel.Sync(Input(playback - 1));
            Frame();
            panel.Pointer(reset.X, reset.Y, Left, false, 0);
            Frame();
            Quiet();
            if (panel.HasGesture || panel.Widgets.ContainsKey("pause:0"))
                throw new InvalidOperationException("Replacement stream inherited a gesture or expansion.");
            Click("stream:0");
            Click("pause:0");
            AudioEvent("pause_toggle", playback - 1);
            Toggle("close:Sound", "sound", false);

            var rect = panel.Rect;
            int right = (int)(rect.X + rect.W - 16), top = (int)rect.Y + 16;
            Edge(right, top, true);
            if (panel.Active) Edge(right, top, false);
            Event("close");
            panel.Suspend();
            if (nk_window_find(ctx, DebugWindow) != 0)
                throw new InvalidOperationException("Closed native debug selector retained its window.");
            panel = new DebugSelector(2);
            panel.Sync(Input(playback));
            Frame();
            if (!panel.Active || panel.HasGesture) throw new InvalidOperationException("Failed to reopen debug selector.");
            Quiet();
            panel.Suspend();
            finish(false);
            if (panel.Active || nk_window_find(ctx, DebugWindow) != 0)
                throw new InvalidOperationException("Debug selector survived retirement.");

            // Share one input/command buffer. A click on the local selector
            // must never become a click on the window underneath it.
            panel = new DebugSelector(3);
            panel.Sync(Input(playback));
            shared = true;
            Frame();
            Toggle("Sound", "sound", true);
            if (otherClicks != 0) throw new InvalidOperationException("Debug click reached the covered window.");
            int outside = (int)(other.X + other.W - 40), y = (int)(other.Y + 10);
            foreach (int down in new[] { 1, 0 })
            {
                if (panel.Pointer(outside, y, Left, down != 0, 0))
                    throw new InvalidOperationException("Debug selector covered a sibling control.");
                nk_input_motion(ctx, outside, y);
                nk_input_button(ctx, Left, outside, y, down);
                Frame();
            }
            if (otherClicks != 1) throw new InvalidOperationException("Sibling lost input while debug was open.");
            Quiet();
            panel.Suspend();
            finish(false);
        });
        Console.WriteLine("NUI DebugSelector resman=1 dm=1 editor=1 revoked=2 shared=1 changeOwner=1 sound=1 seek=1 stale=0 reopen=1 retired=clean");
    }
}
