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
            var under = new UiInputService.PointerUnder(false, false, false);
            if (UiHost.HitTest(x, y) != null || UiHost.AnyKeyboardOwner || UiHost.AnySuppressChords ||
                UiHost.HasPointerGrab || _s.Radial.Open)
                throw new InvalidDataException($"Unexpected spell mouse owner at {x},{y}: {UiHost.HitTest(x, y)}.");
            input.Shift = true;
            try
            {
                var press = UiInputService.RoutePress(button, x, y, under);
                if (press != UiInputService.PointerOutcome.Unclaimed ||
                    !TryChordMouseDown(button, x, y, input.Modifiers) ||
                    !_s.Radial.Open || UiHost.HitTest(x, y) != _s.RadialWin)
                    throw new InvalidDataException($"Shift+Mouse4 failed to open the CX wheel at {press}.");
                var motion = UiInputService.RouteMotion(x + 1, y, under);
                var release = UiInputService.RouteRelease(button, x + 1, y, under);
                Console.WriteLine($"CX spell gesture press={press} wheel={_s.Radial.Open} motion={motion} up={release}");
            }
            finally { input.Shift = false; }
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