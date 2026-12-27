using CX.Framework;
using CX.Services.Quickbar;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Radial;

// Runs with the installed shortcut choices in a real world frame. There is no
// inventory object for this catalog blueprint, so use a targetless quickbar
// menu. Observe the callbacks without dispatching an item use to a server.
public sealed unsafe partial class RadialService
{
    internal static void CheckCascade(MenuActionSource source, Action present)
    {
        var keys = QuickbarService.StandaloneInput!.WindowKey;
        uint Key(string name) => checked((uint)keys(name));
        int calls = 0, chosen = -1;
        RadialMenuRef root = default, child = default;
        void Open()
        {
            var entry = source.Slots(0).Single();
            RadialAction Observe(RadialAction leaf) => leaf with { Activate = () =>
            {
                ++calls;
                chosen = leaf.Index;
                leaf.Activate!();
            } };
            var observed = entry with { Children = () => entry.Children!().Select(Observe).ToArray() };
            OpenStandaloneMenu(RootKind.Quickbar, 0, PlayerIdentity.Sep, 64, 64, [observed]);
            root = _levelMenu[0];
            child = default;
            present();
            var batch = UiHostService.Windows(_window!.DrawBand);
            if (StandaloneDepth != 1 || StandaloneKind != RootKind.Quickbar || root.Source == null ||
                !StandaloneOpen || !UiHost.AnySuppressChords || source.Selection != 0 || batch.CmdN == 0 ||
                batch.VertN == 0 || _menu.Level(0).OpenedMs < 0)
                throw new InvalidDataException($"Missing root or popup pass depth={StandaloneDepth} commands={batch.CmdN}.");
        }
        void Closed(string why)
        {
            if (_root != null || _menu.Open || _ctx.Open || _window!.SuppressChords ||
                _levelMenu.Any(level => !level.IsNull) || StandaloneKind != RootKind.Unknown)
                throw new InvalidDataException($"Retained menu after {why}.");
            foreach (var tree in new[] { root, child })
            {
                if (tree.Source == null) continue;
                try { tree.Source.Entry(0); throw new InvalidDataException($"Live action after {why}."); }
                catch (ObjectDisposedException) { }
            }
        }
        static (int X, int Y) Hover(int level, int slot)
        {
            var rows = _menu.Level(level);
            int row = Array.FindIndex(rows.Items, it => Equals(it.Tag, slot) && !it.Disabled);
            if (row < 0) throw new InvalidDataException($"Missing CX choice {level}/{slot}.");
            int x = (int)(rows.X + rows.W / 2), y = (int)(_menu.RowTop(level, row) + _menu.ItemH / 2);
            if (_menu.ItemAt(level, x, y) != row || !OwnsStandaloneWindow(UiHost.HitTest(x, y)) ||
                !UiHost.DispatchMouseMotion(x, y) || rows.Hover != row)
                throw new InvalidDataException($"Missed CX menu choice {level}/{slot} at {x},{y}.");
            return (x, y);
        }
        static void Press((int X, int Y) p)
        {
            if (!UiHost.DispatchMouseButton(true, 1, p.X, p.Y) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("No CX menu press.");
        }
        static void Up((int X, int Y) p)
        {
            if (!UiHost.DispatchMouseButton(false, 1, p.X, p.Y) || UiHost.HasPointerGrab)
                throw new InvalidDataException("CX lost menu release.");
        }
        void Expand(string? key = null)
        {
            var point = Hover(0, 3);
            if (key == null) { Press(point); Up(point); }
            else if (!UiHost.DispatchKey(Key(key), 0)) throw new InvalidDataException($"CX missed {key}.");
            present();
            child = _levelMenu[1];
            if (StandaloneDepth != 2 || child.Source == null || calls != 0 || source.Selection != 0 ||
                _menu.Level(1).Items.Length != 2 || _menu.Level(1).OpenedMs < 0)
                throw new InvalidDataException($"Invalid CX submenu depth={StandaloneDepth}.");
        }

        try
        {
            try
            {
                OpenStandaloneMenu(RootKind.Quickbar, 0, PlayerIdentity.Sep, 64, 64, []);
                throw new InvalidDataException("Empty menu admitted.");
            }
            catch (InvalidOperationException e) when (e.Message.Contains("refused the standalone cascade")) { }
            Closed("empty root");
            Open();
            foreach (var movement in new[] { Key("Left"), Key("Right") })
                if (movement == 0 || UiHost.DispatchKey(movement, 0) || !StandaloneOpen)
                    throw new InvalidDataException("Menu consumed movement or lost its window keys.");
            Expand("Enter");
            if (!UiHost.DispatchKey(Key("Escape"), 0) || StandaloneDepth != 1 ||
                !UiHost.DispatchKey(Key("Escape"), 0)) throw new InvalidDataException("Missing CX menu Escape.");
            Closed("Escape");
            Open();
            Press((4, 4));
            Closed("outside press");
            Up((4, 4));
            Open();
            Expand();
            var held = Hover(1, 1);
            Press(held);
            CloseStandalone();
            Closed("withdrawal");
            Open();
            Up(held);
            if (!StandaloneOpen || calls != 0 || source.Selection != 0)
                throw new InvalidDataException("Late release reached a new owner.");
            Expand("Kp Enter");
            var hit = Hover(1, 1);
            Press(hit);
            if (source.Selection != 0 || calls != 0) throw new InvalidDataException("Early action.");
            Up(hit);
            Closed("activation");
            if (calls != 1 || chosen != 1 || source.Selection <= 0)
                throw new InvalidDataException($"Incorrect selection {calls}/{chosen}/{source.Selection}.");
            Console.WriteLine($"CX radial cascade empty=refused escape=clean outside=clean stale=refused calls={calls} leaf={chosen} receipt={source.Selection}");
            source.Selection = 0;
        }
        finally { CloseStandalone(); }
    }
}