using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Quickbar;
using CX.Services.Spellbook;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Spellbook
{
    internal sealed partial class SpellbookWindow
    {
        internal (int X, int Y) LevelHit(int level)
        {
            var h = _hits.Single(h => h.Kind == HitKind.LevelPill && h.Index == level);
            return ((int)((h.X0 + h.X1) / 2), (int)((h.Y0 + h.Y1) / 2));
        }
    }

    public sealed partial class SpellbookService
    {
        internal static void CheckMouseRoute()
        {
            const int x = 320, y = 180;
            const byte button = 4;
            var input = WindowInput;
            if (UiHost.HitTest(x, y) != null || UiHost.AnyKeyboardOwner || UiHost.AnySuppressChords ||
                UiHost.HasPointerGrab || _s.Radial.Open)
                throw new InvalidDataException($"Unexpected spell mouse owner at {x},{y}: {UiHost.HitTest(x, y)}.");
            int oldX = input.MouseX, oldY = input.MouseY;
            input.MouseX = x;
            input.MouseY = y;
            void Decline(bool nui = false, bool gui = false, bool current = true)
            {
                var outcome = LiveClient.HudOutcome(null, button, true, x, y, 0, nui, gui);
                int flags = HudPointer.Finish(outcome, true, button, x, y, false, current ? input : null);
                var up = LiveClient.HudOutcome(null, button, false, x, y, 0, nui, gui);
                if (_s.Radial.Open || flags != (nui || gui ? 0 : 4) || up != UiInputService.PointerOutcome.Engine ||
                    HudPointer.Finish(up, false, button, x, y, false, input) != 0)
                    throw new InvalidDataException($"Unexpected spell pointer receipt {outcome}/{up}.");
            }
            try
            {
                Decline();
                input.Shift = true;
                Decline(current: false);
                Decline(nui: true);
                Decline(gui: true);
                input.Modal = true;
                Decline();
                input.Modal = false;
                input.NuiEditing = true;
                Decline();
                input.NuiEditing = false;
                input.KeyboardMode = true;
                Decline();
                input.KeyboardMode = false;
                input.Focused = false;
                Decline();
                input.Focused = true;
                var press = LiveClient.HudOutcome(null, button, true, x, y, 0, false, false);
                if (press != UiInputService.PointerOutcome.Unclaimed ||
                    HudPointer.Finish(press, true, button, x, y, false, input) != 1 || !_s.Radial.Open ||
                    UiHost.HitTest(x, y) != _s.RadialWin)
                    throw new InvalidDataException($"Shift+Mouse4 failed to open the CX wheel at {press}.");
                input.MouseX = x + 1;
                var motion = LiveClient.HudOutcome(null, 0, false, x + 1, y, 0, false, false);
                var release = LiveClient.HudOutcome(null, button, false, x + 1, y, 0, false, false);
                if (!_s.Radial.Open || motion != UiInputService.PointerOutcome.Taken ||
                    release != UiInputService.PointerOutcome.Taken || UiHost.HasPointerGrab)
                    throw new InvalidDataException($"CX lost spell wheel motion or release {motion}/{release}.");
                Console.WriteLine($"CX spell gesture press={press} wheel={_s.Radial.Open} motion={motion} up={release} protected=8");
            }
            finally { input.Shift = false; input.MouseX = oldX; input.MouseY = oldY; }
            if (!StandaloneKey(input.Escape) || _s.Radial.Open || UiHost.HasPointerGrab || UiHost.AnySuppressChords)
                throw new InvalidDataException("CX wheel failed to retire after the mouse chord.");
        }

        internal static void CheckChoice(SpellDropCheck bar, bool reentry, Action present, SeamRegistry registry)
        {
            var input = WindowInput;
            var caster = _s.Snap.Classes.Single();
            var parent = caster.Known.SelectMany(rows => rows).Select(k => SpellbookNative.GetSpellInfo(k.SpellId))
                .First(s => s is { SubSpells.Length: > 1 })!;
            var level = caster.Known.Single(rows => rows.Any(k => k.SpellId == parent.SpellId))
                .Single(k => k.SpellId == parent.SpellId).BaseLevel;
            var (lx, ly) = _s.Book.LevelHit(level);
            input.MouseX = lx;
            input.MouseY = ly;
            if (UiHost.HitTest(lx, ly) != _s.BookWin || !UiHost.DispatchMouseButton(true, 1, lx, ly) ||
                !UiHost.DispatchMouseButton(false, 1, lx, ly) || _s.Book.SelectedLevel != level || UiHost.HasPointerGrab)
                throw new InvalidDataException($"Failed to select the installed master spell level {level}.");
            present();
            // Known rows outside the scroll viewport have no hit. Filter with
            // the live search field before taking the pointer to the row.
            var (tx, ty) = _s.Book.SearchHit();
            input.MouseX = tx;
            input.MouseY = ty;
            if (UiHost.HitTest(tx, ty) != _s.BookWin || !UiHost.DispatchMouseButton(true, 1, tx, ty) ||
                !UiHost.DispatchMouseButton(false, 1, tx, ty) || !StandaloneText(parent.Name) ||
                !StandaloneKey(input.Return) || _s.Book.SearchText != parent.Name || UiHost.AnyKeyboardOwner)
                throw new InvalidDataException($"CX failed to filter the installed book for {parent.SpellId}.");
            present();
            var (x, y) = _s.Book.PreparationHit(parent.SpellId, -1);
            var menu = _s.CtxMenu;
            void Open()
            {
                DragSpell(bar, x, y);
                if (bar.Requests.Count != 0 || menu.Depth != 1 || _s.CtxWin?.SuppressChords != true)
                    throw new InvalidDataException("Master spell bypassed the CX chooser.");
                present();
                var layer = UiHostService.Windows(_s.CtxWin.DrawBand);
                if (!menu.Open || layer.CmdN == 0 || layer.VertN == 0 ||
                    !menu.Level(0).Items.Select(i => ((QuickbarSubAssignTag)i.Tag!).SubSpellId).SequenceEqual(parent.SubSpells))
                    throw new InvalidDataException("Missing CX quickbar spell choices.");
            }
            LiveArea.CheckSpellDrop(registry, bar, reentry, (_, _) =>
            {
                Open();
                if (!StandaloneKey(input.Escape) || menu.Open || bar.Requests.Count != 0)
                    throw new InvalidDataException("Escape assigned a spell.");
                Open();
                int row = reentry ? 0 : parent.SubSpells.Length - 1;
                uint child = parent.SubSpells[row];
                var panel = menu.Level(0);
                int px = (int)(panel.X + panel.W / 2), py = (int)(menu.RowTop(0, row) + menu.ItemH / 2);
                input.MouseX = px;
                input.MouseY = py;
                if (UiHost.HitTest(px, py) != _s.CtxWin || !UiHost.DispatchMouseMotion(px, py) || panel.Hover != row)
                    throw new InvalidDataException("Missing child spell hover.");
                input.Modal = true;
                if (StandaloneKey(input.Return) || !menu.Open || bar.Requests.Count != 0)
                    throw new InvalidDataException("A modal leaked a child spell choice.");
                input.Modal = false;
                bool accepted = reentry ? StandaloneKey(input.KpEnter) :
                    UiHost.DispatchMouseButton(true, 1, px, py) && UiHost.DispatchMouseButton(false, 1, px, py);
                long expected = RustHost.SpellPackId((ushort)child, caster.MultiClassIdx, 0, 0, false);
                if (!accepted || menu.Open || UiHost.HasPointerGrab || UiHost.AnySuppressChords || bar.Picks != 2 ||
                    bar.Requests.Count != 1 || bar.Requests[0] != (bar.Slot, expected, false))
                    throw new InvalidDataException($"Unexpected assignment of master {parent.SpellId} child {child}.");
                Console.WriteLine($"CX spell chooser reentry={reentry} parent={parent.SpellId} child={child} slot={bar.Slot} cancel=clean modal=blocked requests=1");
            });
        }
    }
}

namespace NWNAnalog.Upgrade
{
    internal static class SpellChoiceCheck
    {
        // Spellbook.SelfCheck creates its own book and wheel inside Initialize.
        // Neither belongs to the current physical window.
        private static void CheckDetached(SpellbookWindowInput window, string character, bool active)
        {
            var book = new SpellbookWindow { Open = true };
            var wheel = new SpellRadialWindow();
            wheel.OpenAt(320, 180, 640, 360, character);
            if (SpellbookService.EditorInput(wheel) != null || SpellbookService.EditorInput(book) != null)
                throw new InvalidDataException("Detached spell windows borrowed the player's keys.");
            if (active)
            {
                // Exercise the same New button as Spellbook.SelfCheck with the
                // installed spell snapshot. Only observe the detached callback.
                var face = TextRig.Atlas ?? throw new InvalidDataException("Missing installed spell font.");
                book.Buffs = SpellbookService.StandaloneBook.Buffs;
                string? created = null;
                book.OnBuffNew = name => created = name;
                book.Layout(640, 360, 1f);
                book.ShowBuffTab(true);
                book.Draw(SpellbookService.StandaloneSnapshot, [], null,
                    new VertexBatch(face.SolidU, face.SolidV), new VertexBatch(face.SolidU, face.SolidV), face, face, []);
                float x = book.X + book.W - 126, y = book.Y + 70;
                if (!book.MouseButton(true, 1, x, y) || !book.MouseButton(false, 1, x, y) ||
                    !book.HasOverlay || !book.WantsKeyboard)
                    throw new InvalidDataException("Detached spell sequence editor did not open.");
                book.Type("DungeonX");
                book.Key((int)window.Backspace, 0);
                book.Key((int)window.Return, 0);
                if (!book.WantsKeyboard || created != null || !book.Key(8, 0) || !book.Key(13, 0) ||
                    book.WantsKeyboard || created != "Dungeon")
                    throw new InvalidDataException($"Detached spell editor lost SDL Backspace or Return ({created}).");
                Console.WriteLine("CX spell detached sequence physical=ignored backspace=edited return=committed");
            }
            const int escape = 0x1B;
            if (book.Key((int)window.Escape, 0) || !book.Open ||
                wheel.Key((int)window.Escape, 0) || !wheel.Open ||
                !wheel.Key(0x4000003B, 0) || !wheel.Renaming ||
                !wheel.Key(8, 0) || !wheel.Key(escape, 0) || wheel.Renaming || !wheel.Open ||
                !wheel.Key(escape, 0) || wheel.Open || !book.Key(escape, 0) || book.Open)
                throw new InvalidDataException($"Detached CX spell inputs borrowed a physical window at active={active}.");
            Console.WriteLine($"CX spell detached active={active} windowEscape={window.Escape} physical=ignored rename=cancel book=closed radial=closed");
        }

        internal static void Run(ExtenderLog log, HookService hooks, SeamRegistry registry, bool reentry, Action present, Action<Action?> capture)
        {
            var player = SpellSnapshotCheck.Multiclass();
            var bar = new SpellDropCheck();
            var input = SpellbookService.CheckKeys(bar);
            string assignedIcon = "", assignedTitle = "";
            var casts = new SpellCastCheck();
            var prepare = new SpellPreparationCheck();
            player.Examine = _ => throw new InvalidDataException("Unexpected examine.");
            player.Memorize = prepare.Prepare;
            player.Unmemorize = prepare.Clear;
            player.DirectCast = casts.Record;
            player.Cursor = casts.Target;
            string shortcut = SpellbookKnobs.QuickcastKey.V, wheel = SpellbookKnobs.RadialKey.V;
            bool enabled = SpellbookKnobs.Enabled.V, sound = SpellbookKnobs.Sounds.V;
            int writes = KnobFile.Writes;
            var before = UiHost.Windows.ToArray();
            if (!KnobFile.Holding || !SpellbookService.CheckRetired) throw new InvalidDataException("Old spell player still active.");
            StandaloneSpellCatalog.Bind(player);
            try
            {
                SpellbookKnobs.Enabled.SetTransient(true);
                SpellbookKnobs.Sounds.SetTransient(false);
                SpellbookKnobs.QuickcastKey.SetTransient("Shift+F12");
                SpellbookKnobs.RadialKey.SetTransient("Shift+Mouse4");
                using var windows = new SpellbookWindows(player, input, () => SpellbookService.CheckSettingsKeys(input));
                windows.Activate(log, hooks);
                SpellbookService.CheckMouseRoute();
                SpellbookService.ToggleSpellbook();
                SpellbookService.CheckBuffKeys(present);
                CheckDetached(input, player.CharacterKey, true);
                present();
                SpellbookService.CheckChoice(bar, reentry, present, registry);
                RustHost.SpellUnpackId(bar.Requests.Single().Packed, out ushort spell, out _, out _, out _, out _);
                var info = SpellbookNative.GetSpellInfo(spell) ?? throw new InvalidDataException("Missing assigned spell.");
                assignedIcon = info.Icon;
                assignedTitle = info.Name;
            }
            finally
            {
                try { StandaloneSpellCatalog.Release(player); }
                finally
                {
                    SpellbookKnobs.RadialKey.SetTransient(wheel);
                    SpellbookKnobs.QuickcastKey.SetTransient(shortcut);
                    SpellbookKnobs.Sounds.SetTransient(sound);
                    SpellbookKnobs.Enabled.SetTransient(enabled);
                }
            }
            CheckDetached(input, player.CharacterKey, false);
            var sent = bar.Requests.Single();
            if (QuickbarNative.AssignSpell(sent.Slot, sent.Packed) || bar.Requests.Count != 1 || prepare.Requests.Count != 0 ||
                casts.Casts.Count != 0 || casts.Cursors.Count != 0 || UiHost.HasPointerGrab || UiHost.AnySuppressChords ||
                !SpellbookService.CheckRetired || !UiHost.Windows.SequenceEqual(before) || KnobFile.Writes != writes)
                throw new InvalidDataException("Child spell drop leaked an action or owner.");
            QuickbarServiceCheck.CheckSpell(sent.Slot, sent.Packed, assignedIcon, assignedTitle, reentry, present,
                (x, y) => LiveArea.CheckQuickbarCursor(log, registry, x, y, capture));
        }
    }
}