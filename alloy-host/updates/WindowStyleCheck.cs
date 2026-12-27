using CX.Engine;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class WindowStyleCheck
{
    internal static void Run(uint texture)
    {
        CheckEscape();
        const string prefix = "nui.modelview.";
        if (ServerPolicy.HasPrefix(prefix)) throw new InvalidDataException("Unexpected modelview policy.");
        try
        {
            if (!ServerPolicy.Set(prefix + "opacity", "0.5") || !ServerPolicy.Set(prefix + "fadeout", "100000"))
                throw new InvalidDataException("CX refused the window style.");
            NuklearContext.CheckLocalInput((ctx, clear) =>
            {
                NuiWindowLayout.Attach(ctx);
                try
                {
                    MustReject(() => NuiWindowLayout.Attach(ctx));
                    CheckImage(ctx, texture, closed: false);
                    clear(true);
                    CheckImage(ctx, texture, closed: true);
                    clear(true);
                }
                finally { NuiWindowLayout.Detach(ctx); }
                MustReject(() => NuiWindowLayout.Detach(ctx));
            });

            // Keep the fade policy live. A retained snapshot would link into this empty queue.
            NuklearContext.CheckLocalInput((ctx, clear) =>
            {
                NuiWindowLayout.Attach(ctx);
                try
                {
                    var queue = new NkContext(ctx);
                    RustHost.NuiWindowsApply(ctx, 0);
                    try
                    {
                        if (queue.WindowBegin != 0 || queue.MemAllocated != 0)
                            throw new InvalidDataException("A previous window faded into the new context.");
                    }
                    finally { RustHost.NuiWindowsFinish(ctx); }
                    clear(false);
                }
                finally { NuiWindowLayout.Detach(ctx); }
            });
        }
        finally { ServerPolicy.Set(prefix + "*", ""); }
        if (ServerPolicy.HasPrefix(prefix)) throw new InvalidDataException("Retained modelview policy.");
        Console.WriteLine("CX window style image=255->128 hidden=255 ghost=linked rebound=clean");
    }

    private static void CheckEscape()
    {
        NuklearContext.CheckLocalInput((ctx, clear) =>
        {
            const string first = "JsonWindow::quest", second = "JsonWindow::reply";
            const string collapsed = "JsonWindow::min", fixedPanel = "JsonWindow::status";
            const string outside = "JsonWindow::other", current = "JsonWindow::active";
            static bool Escape(nint owner) => RustHost.UiEscNuiCloseOver(owner, 120, 115, 70, 90);
            void Add(string name, int x, uint flags)
            {
                var bounds = new Nuklear.Bounds { X = x, Y = 100, W = 250, H = 180 };
                int shown = Nuklear.nk_begin_titled(ctx, name, name, bounds, flags | Nuklear.Title);
                try
                {
                    if (shown == 0) throw new InvalidDataException("Missing native Escape target.");
                    if (name == current && RustHost.UiEscNuiCloseOver(ctx, 840, 120, 10, 10))
                        throw new InvalidDataException("Closed an active Nuklear begin.");
                    Nuklear.nk_layout_row_dynamic(ctx, 24, 1);
                    Nuklear.nk_label(ctx, name, Nuklear.TextLeft);
                }
                finally { Nuklear.nk_end(ctx); }
            }
            bool Closed(string name)
            {
                if (Nuklear.nk_window_find(ctx, name) == 0) throw new InvalidDataException("Lost a window before clear.");
                return Nuklear.nk_window_is_closed(ctx, name) != 0;
            }

            if (Escape(ctx)) throw new InvalidDataException("Unbound context took Escape.");
            NuiWindowLayout.Attach(ctx);
            try
            {
                Nuklear.nk_input_begin(ctx);
                Nuklear.nk_input_end(ctx);
                Add(first, 100, Nuklear.Closable);
                Add(second, 110, Nuklear.Closable);
                Add(fixedPanel, 115, 0);
                Add(collapsed, 116, Nuklear.Closable | Nuklear.Minimizable);
                Add(outside, 430, Nuklear.Closable);
                Add("client", 118, Nuklear.Closable);
                Add(current, 810, Nuklear.Closable);
                Nuklear.nk_window_collapse(ctx, collapsed, 0);
                var mini = new NkWindow(Nuklear.nk_window_find(ctx, collapsed));
                if (mini.IsNull || (mini.Flags & Nuklear.Minimized) == 0 || Nuklear.nk_window_is_collapsed(ctx, collapsed) == 0)
                    throw new InvalidDataException("Unexpected native minimized flag.");
                if (!Escape(ctx) || !Closed(second) || Closed(first) || Closed(current))
                    throw new InvalidDataException("Escape missed the upper overlapping server window.");
                if (!Escape(ctx) || !Closed(first) || Escape(ctx) || Closed(collapsed) || Closed(fixedPanel) ||
                    Closed(outside) || Closed("client"))
                    throw new InvalidDataException("Hidden or ineligible windows claimed Escape.");
                Nuklear.nk_window_collapse(ctx, collapsed, 1);
                if (!Escape(ctx) || !Closed(collapsed))
                    throw new InvalidDataException("Restored window did not take Escape.");
                NuklearContext.CheckLocalInput((foreign, _) =>
                {
                    if (Escape(foreign)) throw new InvalidDataException("Foreign context claimed a key.");
                });
            }
            finally { NuiWindowLayout.Detach(ctx); }
            if (RustHost.UiEscNuiCloseOver(ctx, 840, 120, 10, 10) || Closed(current))
                throw new InvalidDataException("Detached context retained Escape access.");
            clear(true);
        });
        Console.WriteLine("CX server escape order=matched hidden=skipped collapsed=restored current=skipped release=clean");
    }

    private static void CheckImage(nint ctx, uint texture, bool closed)
    {
        PreviewViewportCheck.QueueWindow(ctx, texture);
        var queue = new NkContext(ctx);
        var window = new NkWindow(queue.WindowBegin);
        if (window.IsNull || window.Next != 0 || window.Seq != queue.Seq)
            throw new InvalidDataException("Expected one current Nuklear window.");
        var image = FindImage(queue, window, texture);
        ulong allocated = queue.MemAllocated;
        if (closed) Nuklear.nk_window_close(ctx, "modelview");
        if (((window.Flags & NuklearContext.NativeLayout.Hidden) != 0) != closed || image.Color.A != 255)
            throw new InvalidDataException("Unexpected native visibility or initial image alpha.");

        // This CPU queue contains only the live preview image. No font atlas is sampled.
        RustHost.NuiWindowsApply(ctx, 0);
        try
        {
            if (image.Color.A != (closed ? 255 : 128))
                throw new InvalidDataException($"Wrong modelview alpha {image.Color.A}, closed={closed}.");
            if ((window.Next != 0) != closed || queue.MemAllocated != (closed ? ulong.MaxValue : allocated))
                throw new InvalidDataException("Unexpected CX fade-out linkage.");
        }
        finally { RustHost.NuiWindowsFinish(ctx); }
        if (queue.WindowBegin != window.Ptr || window.Next != 0 || queue.MemAllocated != allocated)
            throw new InvalidDataException("CX did not restore the native window queue.");
    }

    private static NkCommandImage FindImage(NkContext queue, NkWindow window, uint texture)
    {
        ulong end = Math.Min(window.BufEnd, queue.MemAllocated);
        for (ulong pos = window.BufBegin; pos < end;)
        {
            var cmd = queue.CommandAt(pos);
            if (cmd.Type == 17) // NK_COMMAND_IMAGE, asserted in nui/context.c
            {
                var image = new NkCommandImage(cmd.Ptr);
                if (image.Handle == unchecked((int)texture)) return image;
            }
            if (cmd.Next <= pos) break;
            pos = cmd.Next;
        }
        throw new InvalidDataException("Missing CX preview texture in the native window.");
    }

    private static void MustReject(Action operation)
    {
        try { operation(); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Duplicate window layout attachment or stale release accepted.");
    }
}
