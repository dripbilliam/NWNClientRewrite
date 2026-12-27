using CX.Framework;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class MenuActionCheck
{
    internal static MenuActionSource? Source;
    internal static Func<MenuTradeInput>? Store;

    internal static void Original(ExtenderLog log, HookService hooks)
    {
        var before = UiHost.Windows.ToArray();
        new RadialService().Initialize(log, hooks);
        if (!before.SequenceEqual(UiHost.Windows) || FrameRegistry.Global.Names(FramePhase.PostPresent).Contains("Radial.service"))
            throw new InvalidDataException("Original radial unexpectedly took the standalone menu.");
        Console.WriteLine("CX radial original windows=0 callbacks=0");
    }

    private static Window? _window;

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        var before = UiHost.Windows.ToArray();
        int WindowKey(string name) => CX.Services.Quickbar.QuickbarService.StandaloneInput!.WindowKey(name);
        RadialService.InstallStandalone(log, hooks, WindowKey);
        _window = UiHost.Windows.Single(RadialService.OwnsStandaloneWindow);
        if (_window.Layer != UiLayer.Popup || !_window.CapturesPointer || _window.Focusable ||
            _window.OnMouseButton == null || _window.OnKey == null || _window.DrawContent == null ||
            _window.SuppressChords || _window.Hit(100, 100) || before.Contains(_window))
            throw new InvalidDataException("Incorrect idle radial window.");
        try { RadialService.InstallStandalone(log, hooks, WindowKey); throw new InvalidDataException("Second menu owner accepted."); }
        catch (InvalidOperationException e) when (e.Message.Contains("Duplicate")) { }
        if (UiHost.Windows.Count != before.Length + 1 || !RadialService.OwnsStandaloneWindow(_window))
            throw new InvalidDataException("Duplicate menu replaced the window.");
    }

    internal static void Release(ExtenderLog log, HookService hooks)
    {
        var first = _window ?? throw new InvalidDataException("Missing menu window.");
        RadialService.ReleaseStandalone();
        if (!FrameRegistry.Global.Sealed || UiHost.Windows.Contains(first) || RadialService.OwnsStandaloneWindow(first))
            throw new InvalidDataException("Retained prior menu window.");
        Install(log, hooks);
        if (_window == first || FrameRegistry.Global.Names(FramePhase.PostPresent).Count(n => n == "Radial.service") != 1)
            throw new InvalidDataException("Menu restart duplicated the service or reused the first window.");
        RadialService.ReleaseStandalone();
        RadialService.ReleaseStandalone();
        if (UiHost.Windows.Contains(_window!) || RadialService.OwnsStandaloneWindow(_window))
            throw new InvalidDataException("Menu release left a window.");
        _window = null;
        Console.WriteLine("CX radial lifecycle windows=1 duplicate=refused restart=fresh callbacks=1 released=True");
    }

    internal static void ReadInstalled()
    {
        var source = Source ?? throw new InvalidDataException("No live item menu source.");
        var parent = source.Slots(0).Single();
        if (parent.Row.Kind != SlotKind.Creator || parent.Index != 3 || parent.Handler != "variants" ||
            parent.Row.Icon != "is_protcircl" || string.IsNullOrWhiteSpace(parent.Row.Label.Split(':').Last()) || parent.Activate != null ||
            parent.Children == null || parent.Row.Disabled)
            throw new InvalidDataException($"Unexpected installed item creator {parent.Row}.");
        try { using var invalid = new RadialMenuSource([parent, parent]); throw new InvalidDataException("Accepted duplicate item slots."); }
        catch (ArgumentException e) when (e.ParamName == "entries") { }
        using var root = new RadialMenuSource([parent]);
        var row = RadialTree.BuildItems(root.Menu).Single();
        if (!row.HasChildren || row.Disabled || row.Icon != parent.Row.Icon ||
            row.Label != parent.Row.Label || row.Count != parent.Row.Count || !Equals(row.Tag, 3))
            throw new InvalidDataException("Incorrect CX root row.");
        var branch = RadialTree.Materialize(root.Menu, 3);
        if (branch.IsNull || branch != RadialTree.Materialize(root.Menu, 3) ||
            !RadialTree.Materialize(root.Menu, 0).IsNull || !RadialTree.Materialize(root.Menu, RadialTree.SlotCount).IsNull)
            throw new InvalidDataException("Invalid repeat or missing child.");
        var children = RadialTree.BuildItems(branch);
        if (children.Length != 2) throw new InvalidDataException("Missing installed item choices.");
        for (int i = 0; i < children.Length; ++i)
        {
            var leaf = branch.Source!.Entry(i)!;
            var choice = children[i];
            if (choice.HasChildren || choice.Disabled || !Equals(choice.Tag, i) || choice.Icon != leaf.Row.Icon ||
                choice.Label != leaf.Row.Label || choice.Count != leaf.Row.Count)
                throw new InvalidDataException("Incorrect CX child row.");
            if (leaf.Row.Kind != SlotKind.Entry || leaf.Handler != "use" || leaf.Index != i ||
                leaf.Row.Icon != (i == 0 ? "is_circevil" : "is_circgood") || leaf.Row.Param != i << 16 ||
                leaf.Row.Label.Length == 0 || leaf.Row.Disabled || leaf.Activate == null || leaf.Children != null)
                throw new InvalidDataException($"Unexpected installed choice {leaf.Row}.");
        }
        if (source.Selection != 0) throw new InvalidDataException("A read activated a menu action.");
        Console.WriteLine($"CX item source {parent.Row.Icon} children={string.Join(',', children.Select(c => c.Icon))} activated=0");
        if (RadialTree.Invoke(root.Menu, 3) || RadialTree.Invoke(branch, -1) || source.Selection != 0)
            throw new InvalidDataException("Activated an invalid entry.");
        root.Dispose();
        try { RadialTree.Invoke(branch, 1); throw new InvalidDataException("Retired menu accepted a choice."); }
        catch (ObjectDisposedException) { }
        if (source.Selection != 0) throw new InvalidDataException("Stale action reached its owner.");
        Console.WriteLine("CX radial tree root=3 child=0,1 retained=True duplicate=refused retired=clean");
    }
}