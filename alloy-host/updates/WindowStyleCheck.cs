using CX.Engine;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class WindowStyleCheck
{
    internal static void Run(uint texture)
    {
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
