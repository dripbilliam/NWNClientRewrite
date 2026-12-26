using CX.Framework;
using CX.Services.Spellbook;
using CX.Ui;

namespace CX.Services.Spellbook
{
    // Observe only during the original UI recorder's visit to the book.
    public sealed partial class SpellbookService
    {
        internal static Window CheckBookWindow => _s.BookWin ?? throw new InvalidDataException("No CX book window.");
        internal static bool CheckRetired => _owner == null && !_s.Ready && _s.BookWin == null &&
            _s.QcWin == null && _s.RadialWin == null && _s.CtxWin == null && _s.Snap.Classes.Count == 0 &&
            _s.Snap.ReadySpells.Count == 0 && _heldFaces.Count == 0 && _s.LoadedCharKey.Length == 0;
        internal static bool CheckOpened => _s.Book.Open && _s.Qc.Open && _s.Ready &&
            _s.Snap.PlayerOid == _owner?.PlayerOid && _s.LoadedCharKey == _owner.CharacterKey &&
            _s.Snap.ReadySpells.Count == 26;
    }
}

namespace NWNAnalog.Upgrade
{
    // The private profile never saves these temporary knob values.
    internal sealed class SpellWindowCheck : IDisposable
    {
        private static CommandRegistry.Command[]? _commands;
        private readonly bool _reentry;
        private readonly SpellbookInput _input;
        private readonly Window[] _before;
        private readonly int _writes;
        private readonly bool _master, _quick, _open, _sounds;
        private int _draws;
        private Window? _book;
        private bool _installed, _bound, _disposed;

        internal SpellWindowCheck(bool reentry, ExtenderLog log, HookService hooks)
        {
            if (!KnobFile.Holding || !GameGate.InGame || !WindowSnap.HasSource(WindowSnap.Order.Settings))
                throw new InvalidDataException($"Missing spell UI context hold={KnobFile.Holding} game={GameGate.InGame} settings={WindowSnap.HasSource(WindowSnap.Order.Settings)}.");
            _reentry = reentry;
            _writes = KnobFile.Writes;
            _before = UiHost.Windows.ToArray();
            _input = SpellSnapshotCheck.Wizard();
            _master = SpellbookKnobs.Enabled.V;
            _quick = SpellbookKnobs.QuickcastEnabled.V;
            _open = SpellbookKnobs.QcOpen.V;
            _sounds = SpellbookKnobs.Sounds.V;
            try
            {
                try { SpellbookService.InstallStandalone(log, hooks, _input); throw new Exception("Admitted absent spell owner."); }
                catch (InvalidOperationException) { }
                StandaloneSpellCatalog.Bind(_input);
                _bound = true;
                SpellbookKnobs.Enabled.SetTransient(true);
                SpellbookKnobs.QuickcastEnabled.SetTransient(true);
                SpellbookKnobs.QcOpen.SetTransient(true);
                SpellbookKnobs.Sounds.SetTransient(false);
                SpellbookService.InstallStandalone(log, hooks, _input);
                _installed = true;
                try { SpellbookService.InstallStandalone(log, hooks, _input); throw new Exception("Duplicate spell window."); }
                catch (InvalidOperationException) { }
                var commands = CommandRegistry.Global.Commands
                    .Where(c => c.Name is "/quickcast" or "/spellradial" or "/autobuff").ToArray();
                if (commands.Length != 3 || (reentry && (_commands == null ||
                    !commands.Zip(_commands).All(p => ReferenceEquals(p.First, p.Second)))))
                    throw new InvalidDataException("Missing or replaced CX spellbook commands.");
                _commands = commands;
                _book = SpellbookService.CheckBookWindow;
                if (UiHost.Windows.Except(_before).Count() != 4 || !UiHost.Windows.Contains(_book) ||
                    !WindowSnap.HasSource(WindowSnap.Order.Spellbook) || !WindowSnap.HasSource(WindowSnap.Order.Quickcast))
                    throw new InvalidDataException("Missing CX spell windows or snap sources.");
                _book.DrawContent += Observe;
                SpellbookService.ToggleSpellbook();
            }
            catch { Dispose(); throw; }
        }

        internal bool Drawn => _draws != 0;

        private void Observe() => _draws++;

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            try
            {
                if (_book != null) _book.DrawContent -= Observe;
                if (_installed) SpellbookService.ReleaseStandalone(_input);
            }
            finally
            {
                if (_bound) StandaloneSpellCatalog.Release(_input);
                SpellbookKnobs.Sounds.SetTransient(_sounds);
                SpellbookKnobs.QcOpen.SetTransient(_open);
                SpellbookKnobs.QuickcastEnabled.SetTransient(_quick);
                SpellbookKnobs.Enabled.SetTransient(_master);
            }
        }

        internal void Verify()
        {
            if (!SpellbookService.CheckOpened || Drawn || LoadScreen.PanelUp)
                throw new InvalidDataException("Spellbook did not open or drew through the loading panel.");
            Dispose();
            Console.WriteLine($"CX spell service reentry={_reentry} windows=4 commands=3 coveredDraws={_draws} ready=26");
            if (!SpellbookService.CheckRetired || !UiHost.Windows.SequenceEqual(_before) ||
                WindowSnap.HasSource(WindowSnap.Order.Spellbook) || WindowSnap.HasSource(WindowSnap.Order.Quickcast) ||
                KnobFile.Writes != _writes || UiHost.HasPointerGrab)
                throw new InvalidDataException("Spellbook window retirement failed.");
        }
    }
}