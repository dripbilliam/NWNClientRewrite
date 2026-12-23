using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Seam;
using CX.Framework;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// SERVER_CONNECT owns the message and Cancel. The installed GUI has no
// progress widget. Submit the server's resource counts directly to Nuklear,
// which CX already flushes as part of this same pregame presentation.
internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private NuklearContext? _transfer;
        private int _completed, _total;
        private int _shownCompleted, _shownTotal, _layers;
        private long _before, _commands;

        internal void ResourceProgress(ExtenderLog log, int completed, int total)
        {
            RequireActive();
            if (Role != Connect || total < 0 || total > 1_000_000 || completed < 0 || completed > total)
                throw new InvalidDataException("Invalid server resource progress.");
            // No invented percentage during manifest lookup or an uncounted check.
            if (total == 0) ReleaseProgress();
            else if (_transfer == null)
            {
                var context = NuklearContext.FromEmbeddedFont(log);
                try
                {
                    context.Bind();
                    nk_input_begin(context.Live.Context);
                    _transfer = context;
                }
                catch { context.Dispose(); throw; }
            }
            _completed = completed;
            _total = total;
        }

        private void ReleaseProgress()
        {
            var context = _transfer;
            _transfer = null;
            _shownCompleted = _shownTotal = _layers = 0;
            _commands = 0;
            context?.Dispose();
        }

        internal unsafe void QueueProgress(int width, int height)
        {
            if (_transfer == null) return;
            if (!_requested || !NuiFlush.OwnsStandalone(_transfer.Live.Context))
                throw new InvalidOperationException("Detached server resource progress.");
            var panel = WindowInputs.PanelRect(_camera, SeamFrame.GuiScale);
            if (!panel.Valid) throw new InvalidOperationException("No CX connection panel rectangle.");
            float h = Math.Min(height, Math.Max(36, 36 * panel.Scale));
            float w = Math.Min(width, panel.W);
            var bounds = new Nuklear.Bounds
            {
                X = Math.Clamp(panel.X + (panel.W - w) / 2, 0, width - w),
                Y = Math.Clamp(height - panel.Y, 0, height - h),
                W = w, H = h
            };
            _before = NuiFlush.StandaloneCommands;
            var ctx = _transfer.Live.Context;
            nk_input_end(ctx);
            try
            {
                bool visible = nk_begin_titled(ctx, "ServerContent", "Server content", bounds, NoScrollbar | NoInput) != 0;
                try
                {
                    if (!visible) throw new InvalidOperationException("Native resource progress unavailable.");
                    nk_layout_row_dynamic(ctx, Math.Max(1, h - 16), 1);
                    nuint value = (nuint)_completed;
                    nk_progress(ctx, &value, (nuint)_total, 0);
                }
                finally { nk_end(ctx); }
            }
            finally { nk_input_begin(ctx); }
        }

        // New lobby data may arrive while the previous view is still on screen.
        private void ProgressPresented()
        {
            if (_transfer == null) return;
            _shownCompleted = _completed;
            _shownTotal = _total;
            _commands = NuiFlush.StandaloneCommands - _before;
            _layers = NuiFlush.StandaloneLayers;
        }

        private object? ProgressReceipt() => _transfer == null ? null : new
        {
            completed = _shownCompleted, total = _shownTotal, active = NuiFlush.OwnsStandalone(_transfer.Live.Context),
            commands = _commands, layers = _layers, queued = (long)_transfer.Queued
        };
    }
}

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreResourceProgress(int view, int completed, int total)
    {
        try
        {
            var browser = RequireBrowser(view);
            if (total > 0) SuspendDebug();
            browser.ResourceProgress(_log!, completed, total);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
