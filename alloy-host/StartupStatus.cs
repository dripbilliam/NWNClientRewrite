using CX.Alloy;
using CX.Framework;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// The menu catalog and its fonts are not yet available. This local window
// uses the same embedded atlas and CX flush as the other local NUI owners.
internal sealed class StartupStatus : IDisposable
{
    private const string Window = "StartupStatus";
    private readonly NuklearContext _owner;
    private readonly record struct Progress(string Text, int Completed, int Total);
    private Progress _input;
    private bool _pending;
    private int _completed, _total;
    private long _frame, _before, _commands;

    internal StartupStatus(ExtenderLog log)
    {
        _owner = NuklearContext.FromEmbeddedFont(log);
        try
        {
            _owner.Bind();
            nk_input_begin(_owner.Live.Context);
        }
        catch { _owner.Dispose(); throw; }
    }

    private bool Active => _owner.Atlas != 0 && NuiFlush.StandaloneLive &&
        NuiFlush.OwnsStandalone(_owner.Live.Context) && VkTextures.Resident(_owner.Atlas);

    internal object Receipt => new {
        active = Active, completed = _completed, total = _total, commands = _commands,
        queued = (long)_owner.Queued
    };

    private static Progress Validate(string text, int completed, int total)
    {
        if (string.IsNullOrWhiteSpace(text) || text.Contains('\0') || completed < 0 || completed > total)
            throw new InvalidDataException("Invalid menu startup status.");
        return new(text, completed, total);
    }

    internal void Update(string text, int completed, int total)
    {
        if (!Active || _pending) throw new InvalidOperationException("Unwritable menu startup status.");
        _input = Validate(text, completed, total);
    }

    internal void Queue(int width, int height)
    {
        if (!Active || _pending || _owner.Queued != 0 || _input.Text == null)
            throw new InvalidOperationException("Unexpected menu startup queue.");
        _frame = NuiFlush.StandaloneFrames;
        _before = NuiFlush.StandaloneCommands;
        Draw(_owner.Live.Context, width, height, _input);
        if (_owner.Queued == 0) throw new InvalidOperationException("Empty menu startup submission.");
        _pending = true;
    }

    private static unsafe Bounds Draw(nint ctx, int width, int height, Progress input)
    {
        if (width <= 0 || height <= 0) throw new InvalidDataException("Invalid menu startup extent.");
        nk_input_end(ctx);
        try
        {
            var screen = new Bounds { W = width, H = height };
            if (nk_window_find(ctx, Window) != 0) nk_window_set_bounds(ctx, Window, screen);
            bool visible = nk_begin_titled(ctx, Window, Window, screen, NoInput | NoScrollbar) != 0;
            try
            {
                if (!visible) throw new InvalidOperationException("Menu startup window unavailable.");
                var content = nk_window_get_content_region(ctx);
                float x = Math.Max(0, 24 - content.X), y = Math.Max(0, 24 - content.Y);
                float w = Math.Max(1, content.W - x);
                nk_layout_space_begin(ctx, Static, content.H, input.Total == 0 ? 1 : 2);
                try
                {
                    nk_layout_space_push(ctx, new Bounds { X = x, Y = y, W = w, H = 24 });
                    nk_label(ctx, input.Text, TextLeft);
                    if (input.Total == 0) return default;
                    nk_layout_space_push(ctx, new Bounds { X = x, Y = y + 30, W = Math.Min(320, w), H = 18 });
                    var bar = nk_widget_bounds(ctx);
                    nuint completed = (nuint)input.Completed;
                    nk_progress(ctx, &completed, (nuint)input.Total, 0);
                    return bar;
                }
                finally { nk_layout_space_end(ctx); }
            }
            finally { nk_end(ctx); }
        }
        finally { nk_input_begin(ctx); }
    }

    internal void Presented()
    {
        long commands = NuiFlush.StandaloneCommands - _before;
        if (!Active || !_pending || NuiFlush.StandaloneFrames != _frame + 1 ||
            NuiFlush.StandaloneLayers <= 0 || commands < NuiFlush.StandaloneLayers || _owner.Queued != 0)
            throw new InvalidOperationException("CX did not consume the menu startup status.");
        _commands = commands;
        _completed = _input.Completed;
        _total = _input.Total;
        _pending = false;
    }

    public void Dispose()
    {
        _owner.Dispose();
        _input = default;
        _pending = false;
    }

    internal static void Check()
    {
        NuklearContext.CheckLocalInput((ctx, finish) =>
        {
            static void Reject(Action submit)
            {
                try { submit(); }
                catch (InvalidDataException) { return; }
                throw new InvalidOperationException("Accepted an invalid menu startup submission.");
            }
            nk_input_begin(ctx);
            var catalog = Validate("Preparing resource catalog…", 0, 0);
            Reject(() => Validate("", 0, 0));
            Reject(() => Validate("invalid\0text", 0, 0));
            Reject(() => Validate("Preparing", -1, 1));
            Reject(() => Validate("Preparing", 1, 0));
            Reject(() => Validate("Preparing", 2, 1));
            Reject(() => Draw(ctx, 0, 600, catalog));
            finish(false);
            if (Draw(ctx, 1280, 800, catalog).W != 0)
                throw new InvalidOperationException("Catalog discovery displayed a numeric progress bar.");
            finish(true);
            var bar = Draw(ctx, 800, 600, Validate("Preparing menu UI: 2 / 3", 2, 3));
            if (bar.W != 320 || bar.H != 18 || nk_window_find(ctx, Window) == 0)
                throw new InvalidOperationException("Missing native menu progress control.");
            finish(true);
            finish(false);
            if (nk_window_find(ctx, Window) != 0)
                throw new InvalidOperationException("Retired menu startup retained a native window.");
        });
        Console.WriteLine("NUI StartupStatus catalog=1 progress=1 rejected=6 retired=clean");
    }
}
