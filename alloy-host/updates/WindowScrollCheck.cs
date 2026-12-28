using CX.Engine;
using CX.Framework;
using CX.Ui;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.Upgrade;

internal static class WindowScrollCheck
{
    internal static unsafe void Original(HookService hooks)
    {
        _ = (NuiKnobs.Enabled, NuiKnobs.Smooth, NuiKnobs.Thumb, NuiKnobs.NuiSounds);
        CX.Ui.UiMotion.SyncToRust();
        var fields = NuiScrollbarsInput.Read();
        if (NuiScrollbarsInput.nwn_nui_scroll_inputs(0) != null)
            throw new InvalidOperationException("Accepted a different scrollbar layout.");
        bool stock = RustHost.NuiScrollbarsInit(hooks, 0);
        Console.WriteLine($"CX scrollbar original installed={stock} native=2 clicked={fields.Clicked} wheel={fields.Wheel} size={fields.Size}");
        if (stock) throw new InvalidDataException("Unexpected executable scrollbar hooks.");
        var visibility = NuiScrollbarsInput.ReadVisibility();
        _ = (NuiKnobs.AutoHide, NuiKnobs.HoverBars);
        if (NuiScrollbarsInput.nwn_nui_scroll_visibility(0) != null || RustHost.NuiScrollbarHideInit(hooks, 0))
            throw new InvalidOperationException("Unexpected executable visibility registration or layout.");
        Console.WriteLine($"CX visibility original installed=False native=2 styles={visibility.StyleV},{visibility.StyleH} " +
            $"size={visibility.BarX},{visibility.BarY} panel={visibility.Panel} end={visibility.End}");
    }

    internal static unsafe void RejectDuplicate(ExtenderLog log, nint ctx)
    {
        using var duplicate = new HookService(log);
        var fields = NuiScrollbarsInput.Read();
        if (NuiScrollbarsInput.cxrs_nui_scroll_attach(ctx, duplicate.RustHandle, &fields, (nuint)sizeof(NuiScrollbarsInput.Inputs)) != 0)
            throw new InvalidDataException("CX accepted a second registrar for the live queue.");
    }

    private static Bounds Thumb(nint ctx, Bounds list, out int alpha)
    {
        var queue = new NkContext(ctx);
        var window = new NkWindow(queue.WindowBegin);
        if (window.IsNull) throw new InvalidDataException("Missing native list window.");
        ulong end = Math.Min(window.BufEnd, queue.MemAllocated);
        // Locate the track by the list's right edge and read its next fill.
        // Both are genuine commands, before the recorder clears the queue.
        bool track = false;
        for (ulong pos = window.BufBegin; pos < end;)
        {
            var cmd = queue.CommandAt(pos);
            if (cmd.Type == 5)
            {
                var box = new NkCommandRectFilled(cmd.Ptr);
                if (track)
                {
                    alpha = box.Color.A;
                    return new Bounds { X = box.X, Y = box.Y, W = box.W, H = box.H };
                }
                track = box.W < box.H && box.X + box.W == list.X + list.W &&
                        box.Y == list.Y && box.H > list.H / 2;
            }
            if (cmd.Next <= pos) break;
            pos = cmd.Next;
        }
        throw new InvalidDataException("Missing native list track or cursor.");
    }

    internal static unsafe void Run(nint ctx, ServerNuiBody body, int width, int height, Action present)
    {
        var queue = new Queue<PointerEvent>();
        Bounds first = default, caption = default, list = default;
        Bounds thumb = default;
        int alpha = -1;
        bool hover = NuiKnobs.HoverBars.V;
        float size = NuiKnobs.Thumb.V;
        bool smooth = NuiKnobs.Smooth.V, sounds = NuiKnobs.NuiSounds.V, audio = UiKnobs.Sounds.V;
        int row = -1, x = 0, y = 0;
        body.InspectWidget = (token, index, box) =>
        {
            if (token == "caption") caption = box;
            if (token == "rows") list = box;
            if (token != "row" || index < 0 || row >= 0) return;
            first = box;
            row = index;
        };
        try
        {
            int Frame(bool rows = true)
            {
                row = -1;
                nk_input_begin(ctx);
                DeliverPointer(ctx, queue, x, y);
                nk_input_end(ctx);
                body.Update();
                if (!body.Draw(ctx, width, height) || (rows && row < 0))
                    throw new InvalidDataException($"Missing installed server list {width}x{height} bounds={list.X},{list.Y},{list.W},{list.H}.");
                if (rows) thumb = Thumb(ctx, list, out alpha);
                present();
                return row;
            }
            // The module's 1100 x 850 root exceeds the installed check surface.
            // Scroll the outer window over its label before targeting a row.
            nk_window_set_bounds(ctx, "JsonWindow::root", new Bounds { W = width, H = height });
            NuiKnobs.Smooth.SetTransient(false);
            Frame(false);
            if (caption.W <= 0 || caption.H <= 0) throw new InvalidDataException("Missing root label.");
            x = (int)(caption.X + caption.W / 2);
            y = (int)(caption.Y + caption.H / 2);
            queue.Enqueue(new PointerEvent(x, y, -2, false, -32));
            Frame(false);
            if (Frame() != 0 || first.W <= 0 || first.H <= 0 || !smooth)
                throw new InvalidDataException("Missing initial module row.");
            x = (int)(first.X + first.W / 2);
            y = (int)(first.Y + first.H / 2);
            queue.Enqueue(new PointerEvent(x, y, -2, false, -12));
            Frame();
            int jump = Frame();
            if (jump <= 0 || Frame() != jump) throw new InvalidDataException("Unexpected disabled glide.");
            queue.Enqueue(new PointerEvent(x, y, -2, false, 12));
            Frame();
            int top = Frame();
            if (top != 0 || thumb.H != 2 * thumb.W || thumb.X + thumb.W > width || thumb.Y + thumb.H > height)
                throw new InvalidDataException($"Missing grown thumb at top {top} {thumb.X},{thumb.Y},{thumb.W},{thumb.H}.");
            var original = thumb;
            NuiKnobs.Thumb.SetTransient(3f);
            Frame();
            if (thumb.H != 3 * original.W) throw new InvalidDataException("CX ignored thumb setting.");
            NuiKnobs.Thumb.SetTransient(size);
            NuiKnobs.Smooth.SetTransient(true);
            queue.Enqueue(new PointerEvent(x, y, -2, false, -12));
            int at = Frame();
            int next = Frame();
            Thread.Sleep(65);
            int later = Frame();
            int last = Frame();
            Console.WriteLine($"CX scrollbar rows={top},{at},{next},{later},{last} jump={jump} thumb={thumb.W}x{thumb.H} pending={queue.Count}");
            if (queue.Count != 0 || at != top || next <= top || next >= jump || last <= next || last > jump)
                throw new InvalidDataException("The live scrollbar did not glide through intermediate rows.");

            void Button(bool down)
            {
                queue.Enqueue(new PointerEvent(x, y, Left, down));
                Frame();
            }
            x = (int)(thumb.X + thumb.W / 2);
            y = (int)(thumb.Y + thumb.H / 2);
            Frame();
            Button(true);
            y += 32;
            Frame();
            // CX reanchors the click at the grown cursor's center. Nuklear
            // would overwrite the original Y between behavior and drawing.
            var fields = NuiScrollbarsInput.Read();
            float held = ((float*)(ctx + fields.ClickedPos))[1];
            float delta = ((float*)(ctx + fields.Delta))[1];
            var dragged = thumb;
            Button(false);
            int moved = Frame();
            Console.WriteLine($"CX scrollbar drag={moved} y={dragged.Y} held={held} delta={delta} released={thumb.Y}");
            if (moved <= jump || dragged.Y <= original.Y || delta != 32 ||
                Math.Abs(dragged.Y + dragged.H / 2 - held) >= 1 || Math.Abs(thumb.Y - dragged.Y) > 1)
                throw new InvalidDataException("CX lost the paired scrollbar draw or the original input delta.");

            var attach = LiveClient.InstalledUiAudio ?? throw new InvalidDataException("Missing area sound device.");
            using var device = attach();
            void Page(bool local, bool global)
            {
                int before = row;
                NuiKnobs.NuiSounds.SetTransient(local);
                UiKnobs.Sounds.SetTransient(global);
                y = (int)(thumb.Y + thumb.H + 8);
                Button(true);
                Button(false);
                if (Frame() <= before) throw new InvalidDataException("Native page press did not move the list.");
                device.Check();
            }
            Page(false, true);
            Page(true, false);
            Page(true, true);
            // Keep the list fixed and move outside its panel. The same
            // server rows and the same native cursor must remain in the queue.
            int active = alpha, savedRow = row;
            NuiKnobs.HoverBars.SetTransient(true);
            x = 20;
            y = 15;
            Frame();
            int away = alpha;
            for (int i = 0; i < 8; i++)
            {
                Thread.Sleep(55);
                Frame();
            }
            Console.WriteLine($"CX visibility list active={active} away={away} dwell={alpha} row={row} hover={NuiKnobs.HoverBars.V}");
            if (active <= 0 || row != savedRow || !NuiKnobs.HoverBars.V)
                throw new InvalidDataException("Lost the list while checking scrollbar visibility.");
            if (NuiScrollbarsInput.cxrs_nui_scroll_detach(ctx + 1) != 0)
                throw new InvalidDataException("Foreign owner released the scrollbar pair.");
            Console.WriteLine("CX scrollbar growth=live drag=paired page=3 audio=local,global,on foreign=refused");
        }
        finally
        {
            body.InspectWidget = null;
            NuiKnobs.HoverBars.SetTransient(hover);
            NuiKnobs.Smooth.SetTransient(smooth);
            NuiKnobs.Thumb.SetTransient(size);
            NuiKnobs.NuiSounds.SetTransient(sounds);
            UiKnobs.Sounds.SetTransient(audio);
        }
    }
}
