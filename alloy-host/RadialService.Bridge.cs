#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;

namespace CX.Services.Radial;

public sealed unsafe partial class RadialService
{
    // The registration belongs to the process registry. Its service is idle
    // while the menu is closed, including the gap between two window owners.
    private static bool _standaloneHost, _standaloneRegistered;

    internal static bool OwnsStandaloneWindow(Window? window) =>
        _standaloneHost && window != null && ReferenceEquals(window, _window);

    internal static void InstallStandalone(ExtenderLog log, HookService hooks, Func<string, int> windowKey)
    {
        var frames = FrameRegistry.Global;
        int prior = frames.Names(FramePhase.PostPresent).Count(n => n == "Radial.service");
        if (_standaloneHost || _window != null || prior != (_standaloneRegistered ? 1 : 0) ||
            frames.Sealed && !_standaloneRegistered)
            throw new InvalidOperationException("Duplicate or late CX menu startup.");
        _windowKey = windowKey ?? throw new ArgumentNullException(nameof(windowKey));
        _standaloneHost = true;
        try
        {
            new RadialService().Initialize(log, hooks);
            _standaloneRegistered = frames.Names(FramePhase.PostPresent).Count(n => n == "Radial.service") == 1;
            if (!_standaloneRegistered || _window == null || !UiHost.Windows.Contains(_window))
                throw new InvalidOperationException("CX did not register the radial service.");
        }
        catch { ReleaseStandalone(); throw; }
    }

    private sealed record StandaloneRoot(RootKind Kind, uint Target, string? Title, string Identity,
                                         int X, int Y, RadialMenuSource Tree, MenuSelfInput? Player)
    {
        internal MenuArtwork Art { get; } = new();
    }
    private static StandaloneRoot? _root;
    private static Func<string, int>? _windowKey;

    internal static bool StandaloneOpen => _root != null && _menu.Open;
    internal static int StandaloneDepth => _root == null ? 0 : _menu.Depth;
    internal static RootKind StandaloneKind => _root?.Kind ?? RootKind.Unknown;
    internal static uint StandaloneTarget => _root?.Target ?? 0;
    internal static uint StandaloneItemId => _root is { Title: not null } item ? item.Target : 0;
    internal static string? StandaloneTitle => _root?.Title;
    internal static CascadeMenu StandaloneMenu => _menu;
    internal static CascadeMenu StandaloneContext => _ctx;

    internal static void OpenStandaloneItem(uint id, string title, string identity, int x, int y, RadialAction[] slots, MenuTradeInput? trade)
    {
        ArgumentNullException.ThrowIfNull(title);
        if (!ItemArtwork.StandaloneItemCells(id, out _, out _))
            throw new InvalidOperationException("An inventory menu requires a disclosed item.");
        OpenRoot(RootKind.Item, id, title, identity, x, y, slots, trade);
    }

    internal static void OpenStandaloneMenu(RootKind kind, uint target, string identity, int x, int y, RadialAction[] slots, MenuTradeInput? trade = null)
        => OpenRoot(kind, target, null, identity, x, y, slots, trade);

    private static void OpenRoot(RootKind kind, uint target, string? title, string identity, int x, int y, RadialAction[] slots, MenuTradeInput? trade = null)
    {
        if (!_standaloneHost || _window == null || _windowKey == null || _root != null ||
            !GameGate.InModule || !RadialKnobs.Enabled.V || !ItemArtwork.Standalone)
            throw new InvalidOperationException("Inactive or already occupied CX menu.");
        ArgumentException.ThrowIfNullOrEmpty(identity);
        if (!Enum.IsDefined(kind) || kind is RootKind.Unknown or RootKind.ChatWindow)
            throw new ArgumentOutOfRangeException(nameof(kind));
        var keys = new CascadeMenu.NavigationKeys(checked((uint)_windowKey("Enter")),
            checked((uint)_windowKey("Kp Enter")), checked((uint)_windowKey("Escape")));
        if (keys.Enter == 0 || keys.KeypadEnter == 0 || keys.Escape == 0 ||
            keys.Enter == keys.KeypadEnter || keys.Enter == keys.Escape || keys.KeypadEnter == keys.Escape)
            throw new InvalidOperationException("Invalid CX menu keys.");
        var root = new StandaloneRoot(kind, target, title, identity, x, y, new RadialMenuSource(slots, trade), MenuSelfInput.Current);
        _root = root;
        try
        {
            _menu.WindowKeys = _ctx.WindowKeys = keys;
            _skin.Raw.BindCatalog(TexRegistry.TextureFiles!);
            if (!OpenCascade(root.Tree.Menu))
                throw new InvalidOperationException("CX refused the standalone cascade.");
        }
        catch { Close(CloseArea); throw; }
    }

    private static void ReleaseRoot()
    {
        if (_root == null) return;
        _root.Art.Dispose();
        _root.Player?.Dispose();
        _root.Tree.Dispose();
        _root = null;
        _menu.WindowKeys = _ctx.WindowKeys = null;
        _skin.Raw.ReleaseStandalone();
    }

    internal static void CloseStandalone()
    {
        if (_standaloneHost) Close(CloseArea);
    }

    internal static void ReleaseStandalone()
    {
        if (!_standaloneHost) return;
        try { CloseStandalone(); }
        finally
        {
            if (_window != null) UiHost.Unregister(_window);
            _window = null;
            _standaloneHost = false;
            _windowKey = null;
            _pressOwned = false;
            _log = null;
            _atlas = null;
            _batch = _ctxBatch = null;
            _skin.Raw.ReleaseStandalone();
            if (_face.Px > 0f)
            {
                TextRig.ReleaseFace(_face.Face, _face.Px, FaceOwner);
                _face.Px = 0f;
            }
        }
    }
}
#endif