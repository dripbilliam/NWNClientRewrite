using CX.Framework;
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
    }

    internal static void Run(nint ctx, ServerNuiBody body, int width, int height, Action present)
    {
        var queue = new Queue<PointerEvent>();
        Bounds first = default, caption = default, list = default;
        bool smooth = NuiKnobs.Smooth.V;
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
                present();
                return row;
            }
            // The module's 1100 x 850 root exceeds the installed check surface.
            // Scroll the outer window over its label before targeting a row.
            NuiKnobs.Smooth.SetTransient(false);
            Frame(false);
            if (caption.W <= 0 || caption.H <= 0) throw new InvalidDataException("Missing root label.");
            x = (int)(caption.X + caption.W / 2);
            y = (int)(caption.Y + caption.H / 2);
            queue.Enqueue(new PointerEvent(x, y, -2, false, -32));
            Frame(false);
            int top = Frame();
            Console.WriteLine($"CX scrollbar viewport={width}x{height} list={list.X},{list.Y},{list.W},{list.H} first={first.X},{first.Y},{first.W},{first.H}");
            NuiKnobs.Smooth.SetTransient(smooth);
            x = (int)(first.X + first.W / 2);
            y = (int)(first.Y + first.H / 2);
            if (top != 0 || first.W <= 0 || first.H <= 0 || Frame() != 0)
                throw new InvalidDataException("Missing initial module row.");
            queue.Enqueue(new PointerEvent(x, y, -2, false, -12));
            int at = Frame();
            int next = Frame();
            Thread.Sleep(50);
            int later = Frame();
            int last = Frame();
            Console.WriteLine($"CX scrollbar rows={top},{at},{next},{later},{last} smooth={NuiKnobs.Smooth.V} thumb={NuiKnobs.Thumb.V} pending={queue.Count}");
            if (queue.Count != 0 || last <= top) throw new InvalidDataException("Module did not scroll.");
        }
        finally { body.InspectWidget = null; NuiKnobs.Smooth.SetTransient(smooth); }
    }
}
