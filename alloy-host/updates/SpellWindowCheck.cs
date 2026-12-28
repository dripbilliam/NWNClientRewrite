using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Spellbook;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Spellbook
{
    // Test-only observations of the actual per-window draw lists.
    public sealed partial class SpellbookService
    {
        internal static Window CheckBookWindow => _s.BookWin ?? throw new InvalidDataException("No CX book window.");
        internal static Window CheckQuickWindow => _s.QcWin ?? throw new InvalidDataException("No Quickcast window.");
        internal static Skin[] CheckSkins() =>
            [_s.BookSkin.Raw, _s.BookOverSkin.Raw, _s.QcSkin.Raw, _s.QcTipSkin.Raw, _s.RadialSkin.Raw, _s.CtxSkin.Raw];
        internal static bool OwnsIcon(uint texture) => _spellImages.Values.Any(id =>
            TexRegistry.TryResident(id, out uint active, out _) && active == texture);
        internal static string[] HeldIconNames() => _spellImages.Keys.ToArray();
        internal static int CheckIcon(string name) => StandaloneSpellTexture(name);
        internal static bool CheckRetired => _windowInput == null && _owner == null && !_s.Ready && _s.BookWin == null &&
            _s.QcWin == null && _s.RadialWin == null && _s.CtxWin == null && _s.Snap.Classes.Count == 0 &&
            _s.Snap.ReadySpells.Count == 0 && _heldFaces.Count == 0 &&
            _spellFiles == null && _spellImages.Count == 0 && _s.LoadedCharKey.Length == 0 &&
            _spellObservers.Count == 0 && StandaloneDraws == (0, 0, 0, 0);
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
        private readonly SpellbookWindowInput _window;
        private readonly List<uint> _examined = [];
        private readonly SpellCastCheck _casts = new();
        private readonly SpellPreparationCheck _preparation = new();
        private readonly (byte, byte, uint) _withdrawn;
        private readonly uint _door;
        private uint _contextSpell;
        private readonly Window[] _before;
        private readonly int _writes;
        private readonly SpellSoundCheck _audio = new();
        private readonly SpellDropCheck _bar = new();
        private readonly bool _master, _quick, _open;
        private readonly List<(Window Window, Action Draw)> _callbacks = [];
        private int _draws, _bookIcons, _quickIcons, _skinDraws;
        private readonly string _shortcut, _radialShortcut;
        private readonly SpellbookWindows _windows;
        private bool _bound, _disposed;

        internal SpellWindowCheck(bool reentry, ExtenderLog log, HookService hooks)
        {
            if (!KnobFile.Holding || !GameGate.InGame || !WindowSnap.HasSource(WindowSnap.Order.Settings))
                throw new InvalidDataException($"Missing spell UI context hold={KnobFile.Holding} game={GameGate.InGame} settings={WindowSnap.HasSource(WindowSnap.Order.Settings)}.");
            _reentry = reentry;
            _writes = KnobFile.Writes;
            _before = UiHost.Windows.ToArray();
            _input = SpellSnapshotCheck.Wizard(out _door, out _withdrawn);
            _input.Memorize = _preparation.Prepare;
            _input.Unmemorize = _preparation.Clear;
            _input.DirectCast = _casts.Record;
            _input.Cursor = _casts.Target;
            _window = SpellbookService.CheckKeys(_bar);
            _shortcut = SpellbookKnobs.QuickcastKey.V;
            _radialShortcut = SpellbookKnobs.RadialKey.V;
            int bindings = 0;
            _windows = new(_input, _window, () =>
            {
                if (!_bound) throw new InvalidOperationException("Read settings keys before the player.");
                ++bindings;
                return SpellbookService.CheckSettingsKeys(_window);
            });
            _master = SpellbookKnobs.Enabled.V;
            _quick = SpellbookKnobs.QuickcastEnabled.V;
            _open = SpellbookKnobs.QcOpen.V;
            try
            {
                try { SpellbookService.InstallStandalone(log, hooks, _input, _window); throw new Exception("Admitted absent spell owner."); }
                catch (InvalidOperationException) { }
                StandaloneSpellCatalog.Bind(_input);
                _bound = true;
                try { SpellbookService.InstallStandalone(log, hooks, _input, _window); throw new Exception("Missing Examine callback."); }
                catch (InvalidOperationException) { }
                _input.Examine = _examined.Add;
                _input.DirectCast = null;
                try { SpellbookService.InstallStandalone(log, hooks, _input, _window); throw new Exception("Missing direct cast."); }
                catch (InvalidOperationException) { }
                _input.DirectCast = _casts.Record;
                _input.Cursor = null;
                try { SpellbookService.InstallStandalone(log, hooks, _input, _window); throw new Exception("Missing target cursor."); }
                catch (InvalidOperationException) { }
                _input.Cursor = _casts.Target;
                _input.Memorize = null;
                try { SpellbookService.InstallStandalone(log, hooks, _input, _window); throw new Exception("Missing prepare request."); }
                catch (InvalidOperationException) { }
                _input.Memorize = _preparation.Prepare;
                _input.Unmemorize = null;
                try { SpellbookService.InstallStandalone(log, hooks, _input, _window); throw new Exception("Missing forget request."); }
                catch (InvalidOperationException) { }
                _input.Unmemorize = _preparation.Clear;
                uint tab = _window.Tab;
                _window.Tab = _window.Escape;
                try { _windows.Activate(log, hooks); throw new Exception("Duplicate spell key."); }
                catch (InvalidDataException) { }
                finally { _window.Tab = tab; }
                if (!SpellbookService.CheckRetired || !UiHost.Windows.SequenceEqual(_before) ||
                    _windows.Installed || KnobPanelService.StandalonePanel?.WindowInput != null || bindings != 1)
                    throw new InvalidDataException("A refused key set retained the spell service.");
                SpellbookKnobs.Enabled.SetTransient(true);
                SpellbookKnobs.QuickcastEnabled.SetTransient(true);
                SpellbookKnobs.QcOpen.SetTransient(true);
                SpellbookKnobs.QuickcastKey.SetTransient("Shift+F12");
                SpellbookKnobs.RadialKey.SetTransient("Shift+Mouse3");
                _audio.Start();
                _windows.Activate(log, hooks);
                _windows.Activate(log, hooks);
                if (!_windows.Installed || bindings != 2) throw new InvalidDataException("Repeated spell admission.");
                SpellbookService.CheckShortcut();
                try { SpellbookService.InstallStandalone(log, hooks, _input, _window); throw new Exception("Duplicate spell window."); }
                catch (InvalidOperationException) { }
                var commands = CommandRegistry.Global.Commands
                    .Where(c => c.Name is "/quickcast" or "/spellradial" or "/autobuff").ToArray();
                if (commands.Length != 3 || (reentry && (_commands == null ||
                    !commands.Zip(_commands).All(p => ReferenceEquals(p.First, p.Second)))))
                    throw new InvalidDataException("Missing or replaced CX spellbook commands.");
                _commands = commands;
                var book = SpellbookService.CheckBookWindow;
                if (UiHost.Windows.Except(_before).Count() != 4 || !UiHost.Windows.Contains(book) ||
                    !WindowSnap.HasSource(WindowSnap.Order.Spellbook) || !WindowSnap.HasSource(WindowSnap.Order.Quickcast))
                    throw new InvalidDataException("Missing CX spell windows or snap sources.");
                Observe(book, true);
                Observe(SpellbookService.CheckQuickWindow, false);
                SpellbookService.ToggleSpellbook();
            }
            catch { Dispose(); throw; }
        }

        internal bool Drawn => _draws != 0;

        internal void AfterPresentation(int frame, CX.Alloy.Seam.SeamRegistry registry)
        {
            var draws = SpellbookService.StandaloneDraws;
            if (draws != (frame + 1, frame + 1, frame >= 1 ? 1 : 0, frame >= 2 ? 1 : 0) ||
                !SpellbookService.StandaloneBook.Open || !SpellbookService.StandaloneQuickcast.Open ||
                SpellbookService.StandaloneRadial.Open != (frame == 1) ||
                SpellbookService.StandaloneContext.Open != (frame == 2) ||
                SpellbookService.StandaloneSnapshot.PlayerOid != _input.PlayerOid)
                throw new InvalidDataException($"Unexpected CX spell window recording at {frame}: {draws}.");
            if (frame == 0) SpellbookService.CheckWheelOpen();
            if (frame == 1)
            {
                SpellbookService.CheckWheelKeys(_reentry);
                AlloyHost.LiveArea.CheckSpellDrop(registry, _bar, _reentry, SpellbookService.CheckDrop);
                SpellbookService.CheckPreparation(_preparation, _withdrawn, afterRedraw: false);
                _contextSpell = SpellbookService.CheckContextOpen();
            }
            if (frame == 2)
            {
                SpellbookService.CheckContextKeys(_contextSpell, _examined);
                SpellbookService.CheckPreparation(_preparation, _withdrawn, afterRedraw: true);
                SpellbookService.CheckCastRoutes(_casts, _door);
                SpellbookService.CheckBookKeys();
            }
        }

        private void Observe(Window window, bool book)
        {
            var draw = window.DrawContent ?? throw new InvalidDataException("Window has no draw callback.");
            _callbacks.Add((window, draw));
            window.DrawContent = () =>
            {
                var layer = UiHostService.Windows(window.DrawBand);
                int first = layer.CmdN;
                draw();
                if (!TextRig.RecordingInto(layer) || !SpellbookService.CheckOpened)
                    throw new InvalidDataException("Lost native recorder or active spell owner.");
                ++_draws;
                for (int i = first; i < layer.CmdN; ++i)
                {
                    ref var cmd = ref layer.Cmds[i];
                    if (cmd.Kind is not (UiDrawKind.Icon or UiDrawKind.Skin)) continue;
                    if (cmd.Count < 6 || !VkTextures.Resident(cmd.Tex))
                        throw new InvalidDataException("Empty or unbound spell artwork.");
                    if (cmd.Kind == UiDrawKind.Skin) ++_skinDraws;
                    else
                    {
                        if (!SpellbookService.OwnsIcon(cmd.Tex))
                            throw new InvalidDataException("Unowned spell icon draw.");
                        if (book) ++_bookIcons;
                        else ++_quickIcons;
                    }
                }
            };
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            try
            {
                foreach (var (window, draw) in _callbacks) window.DrawContent = draw;
                _callbacks.Clear();
                _windows.Dispose();
            }
            finally
            {
                try { if (_bound) StandaloneSpellCatalog.Release(_input); }
                finally
                {
                    try { _audio.Dispose(); }
                    finally
                    {
                        SpellbookKnobs.RadialKey.SetTransient(_radialShortcut);
                        SpellbookKnobs.QuickcastKey.SetTransient(_shortcut);
                        SpellbookKnobs.QcOpen.SetTransient(_open);
                        SpellbookKnobs.QuickcastEnabled.SetTransient(_quick);
                        SpellbookKnobs.Enabled.SetTransient(_master);
                    }
                }
            }
        }

        internal void Verify()
        {
            var skins = SpellbookService.CheckSkins();
            var names = SpellbookService.HeldIconNames();
            Console.WriteLine($"CX spell artwork draws={_draws} book={_bookIcons} quick={_quickIcons} skin={_skinDraws} held={names.Length}");
            if (!SpellbookService.CheckOpened || LoadScreen.PanelUp || _draws != 6 ||
                _bookIcons == 0 || _quickIcons == 0 || _skinDraws == 0 || names.Length == 0)
                throw new InvalidDataException("Missing spellbook or Quickcast artwork.");
            int held = SpellbookService.StandaloneIconCount;
            int resident = names.Count(name => SpellbookService.ResidentSpellIcon(name) != 0);
            if (held != names.Length || resident == 0 || SpellbookService.ResidentSpellIcon("unheld") != 0 ||
                SpellbookService.StandaloneIconCount != held)
                throw new InvalidDataException("Invalid read-only spell artwork diagnostic.");
            Console.WriteLine($"CX spell recordings draws={SpellbookService.StandaloneDraws} resident={resident} held={held}");
            if (names.Any(name => TexRegistry.Forget(name)))
                throw new InvalidDataException("Released a spell icon while drawing.");
            _audio.Verify();
            SpellbookService.RememberCastOwner();
            Dispose();
            if (KnobPanelService.StandalonePanel?.WindowInput != null || _windows.Installed)
                throw new InvalidDataException("Retained spell window key owner.");
            _bar.VerifyReleased();
            SpellbookService.CheckPreparationRelease(_preparation, _reentry);
            SpellbookService.CheckCastRelease(_casts, _reentry);
            try { SpellbookNative.ExamineSpell(_contextSpell); throw new Exception("Accepted a stale Examine request."); }
            catch (InvalidOperationException) { }
            if (_examined.Count != 3) throw new InvalidDataException("Examine outlived its spell player.");
            if (SpellbookService.ResidentSpellIcon(names[0]) != 0 || SpellbookService.StandaloneIconCount != 0 ||
                skins.Any(skin => !skin.ReleasedForCheck) || names.Any(name => !TexRegistry.Forget(name)))
                throw new InvalidDataException("A spell image stayed referenced.");
            try { SpellbookService.CheckIcon(names[0]); throw new InvalidDataException("Accepted stale spell art."); }
            catch (InvalidOperationException) { }
            Console.WriteLine($"CX spell service reentry={_reentry} windows=4 commands=3 coveredDraws=0 ready=26 textured=both released={names.Length}");
            if (!SpellbookService.CheckRetired || !UiHost.Windows.SequenceEqual(_before) ||
                WindowSnap.HasSource(WindowSnap.Order.Spellbook) || WindowSnap.HasSource(WindowSnap.Order.Quickcast) ||
                KnobFile.Writes != _writes || UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner ||
                UiHost.AnySuppressChords || SpellbookService.StandaloneKey(_window.Tab) || SpellbookService.StandaloneText("gone"))
                throw new InvalidDataException("Spellbook window retirement failed.");
        }
    }
}