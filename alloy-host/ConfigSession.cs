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
    internal ConfigWindow Window { get; } = new();
    internal int PreMainView { get; }
    internal long Connection { get; }
    internal nint Context => !_closed ? _owner.Live.Context : throw new ObjectDisposedException(nameof(ConfigSession));

    internal ConfigSession(int view, ExtenderLog log)
    {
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

    internal ConfigSession(long connection, ServerNuiSession server)
    {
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

public static unsafe partial class LiveClient
{
    internal static ConfigSession? _config;

    internal static void OpenConfig(int preMainView, long connection)
    {
        RequireOwner();
        if (_config != null || _ui == 0 || _loading != null)
            throw new InvalidOperationException("Invalid Game Options admission.");
        SuspendDebug();
        if (preMainView > 0)
        {
            var menu = RequirePreMain(preMainView);
            if (connection != -1 || menu.Multiplayer || _nui != null)
                throw new InvalidOperationException("Stale pregame Game Options owner.");
            menu.CutHint();
            _preMainShown = false;
            _config = new ConfigSession(preMainView, _log!);
        }
        else
        {
            var session = Nui(connection);
            if (preMainView != 0 || _area is not { Ready: true })
                throw new InvalidOperationException("Stale in-game Game Options owner.");
            _config = new ConfigSession(connection, session);
        }
    }

    internal static void CloseConfig()
    {
        if (_config == null) return;
        RequireOwner();
        var config = _config;
        _config = null;
        config.Dispose();
    }
}
