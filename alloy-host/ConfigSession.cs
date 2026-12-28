using CX.Framework;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

// A menu owns its context. The in-game editor borrows the connection's
// existing context, including its atlas and single CX flush registration.
internal sealed class ConfigSession : IDisposable
{
    private readonly NuklearContext _owner;
    private readonly ServerNuiSession? _server;
    private bool _closed, _shown;
    internal ConfigWindow Window { get; }
    internal int PreMainView { get; }
    internal long Connection { get; }
    internal nint Context => !_closed ? _owner.Live.Context : throw new ObjectDisposedException(nameof(ConfigSession));

    internal ConfigSession(int view, ExtenderLog log, ConfigWindow window)
    {
        Window = window;
        PreMainView = view;
        Connection = -1;
        _owner = NuklearContext.FromEmbeddedFont(log);
        try
        {
            _owner.Bind();
            nk_input_begin(Context);
        }
        catch { _owner.Dispose(); throw; }
    }

    internal ConfigSession(long connection, ServerNuiSession server, ConfigWindow window)
    {
        Window = window;
        Connection = connection;
        _server = server;
        server.LendToConfig();
        _owner = server.Owner;
    }

    internal void Queue(int width, int height, bool covered)
    {
        var ctx = Context;
        if (covered || Window.Covered)
        {
            if (_shown) Window.CancelInput(ctx);
            _shown = false;
            return;
        }
        Window.DeliverInput(ctx);
        nk_input_end(ctx);
        try { Window.Draw(ctx, width, height); }
        finally { nk_input_begin(ctx); }
        _shown = true;
    }

    public void Dispose()
    {
        if (_closed) return;
        try { Window.CancelInput(Context); }
        finally
        {
            _closed = true;
            if (_server != null) _server.ReturnFromConfig();
            else _owner.Dispose();
        }
    }
}
