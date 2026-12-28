#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Ui;

namespace CX.Services.Spellbook;

// The catalog and player must remain bound until all four CX windows retire.
// Only commands live for the lifetime of the process.
public sealed partial class SpellbookService
{
    private static ServiceState _s = new();
    private static SpellbookInput? _owner;
    private static bool _commandsRegistered;
    private static readonly HashSet<(string Name, float Size)> _heldFaces = new();

    private static SpellbookInput? ActiveSpellPlayer =>
        _s.Ready && GameGate.InGame && _owner is { } player &&
        player == StandaloneSpellCatalog.Owner && player.PlayerOid is not (0 or TargetSnapshot.Invalid) &&
        _s.Snap.PlayerOid == player.PlayerOid && _s.Snap.CharacterKey == player.CharacterKey &&
        player.HasPlayerData() ? player : null;

    internal static void InstallStandalone(ExtenderLog log, HookService hooks, SpellbookInput player,
                                           SpellbookWindowInput window)
    {
        if (_owner != null || !ReferenceEquals(StandaloneSpellCatalog.Owner, player) || !player.HasPlayerData() ||
            player.Examine == null || player.DirectCast == null || player.Cursor == null ||
            player.Memorize == null || player.Unmemorize == null ||
            player.PlayerOid is 0 or TargetSnapshot.Invalid ||
            WindowSnap.HasSource(WindowSnap.Order.Spellbook) ||
            WindowSnap.HasSource(WindowSnap.Order.Quickcast))
            throw new InvalidOperationException("Missing or already owned CX spellbook session.");
        window.Validate();
        _s.CtxMenu.WindowKeys = new CascadeMenu.NavigationKeys(window.Return, window.KpEnter, window.Escape);
        _owner = player;
        _windowInput = window;
        try
        {
            BindStandaloneArt();
            new SpellbookService().Initialize(log, hooks);
            if (!_s.Ready) throw new InvalidOperationException("CX did not start the spellbook service.");
            ObserveSpellWindows();
        }
        catch
        {
            ReleaseStandalone(player);
            throw;
        }
    }

    private static void RequireStandalonePlayer()
    {
        if (_s.Ready || _owner == null || _owner != StandaloneSpellCatalog.Owner)
            throw new InvalidOperationException("No pending CX spellbook admission.");
    }

    private static void RegisterStandaloneCommands()
    {
        if (_commandsRegistered) return;
        var registry = CommandRegistry.Global;
        int count = registry.Commands.Count;
        RegisterCommands();
        if (registry.Commands.Count != count + 3)
            throw new InvalidOperationException("CX spellbook command collision.");
        _commandsRegistered = true;
    }

    private static void RememberStandaloneFaces(string face, float body, float small)
    {
        _heldFaces.Add((face, body));
        _heldFaces.Add((face, small));
    }

    internal static void ReleaseStandalone(SpellbookInput player)
    {
        if (_owner != player) throw new InvalidOperationException("Stale CX spellbook release.");
        try
        {
            UiHost.RemoveChordConsumer(_chord);
            OnAreaTransition();
            _s.Qc.Open = false;
            _s.Qc.CancelPlacement();
        }
        finally
        {
            ReleaseSpellObservers();
            WindowSnap.Unregister(WindowSnap.Order.Spellbook);
            WindowSnap.Unregister(WindowSnap.Order.Quickcast);
            if (_s.CtxWin != null) UiHost.Unregister(_s.CtxWin);
            if (_s.RadialWin != null) UiHost.Unregister(_s.RadialWin);
            if (_s.QcWin != null) UiHost.Unregister(_s.QcWin);
            if (_s.BookWin != null) UiHost.Unregister(_s.BookWin);
            ReleaseStandaloneArt();
            foreach (var face in _heldFaces) TextRig.ReleaseFace(face.Name, face.Size, FaceOwner);
            _heldFaces.Clear();
            _s = new();
            _windowInput = null;
            _owner = null;
            ClearWindowKeys();
        }
    }
}
#endif