using CX.Framework;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class MenuActionCheck
{
    internal static MenuActionSource? Source;

    internal static void Original(ExtenderLog log, HookService hooks)
    {
        var before = UiHost.Windows.ToArray();
        new RadialService().Initialize(log, hooks);
        if (!before.SequenceEqual(UiHost.Windows) || FrameRegistry.Global.Names(FramePhase.PostPresent).Contains("Radial.service"))
            throw new InvalidDataException("Original radial unexpectedly took the standalone menu.");
        Console.WriteLine("CX radial original windows=0 callbacks=0");
    }

    internal static void ReadInstalled()
    {
        var source = Source ?? throw new InvalidDataException("No live item menu source.");
        var parent = source.Slots(0).Single();
        if (parent.Row.Kind != SlotKind.Creator || parent.Index != 3 || parent.Handler != "variants" ||
            parent.Row.Icon != "is_protcircl" || string.IsNullOrWhiteSpace(parent.Row.Label.Split(':').Last()) || parent.Activate != null ||
            parent.Children == null || parent.Row.Disabled)
            throw new InvalidDataException($"Unexpected installed item creator {parent.Row}.");
        var children = parent.Children();
        if (children.Length != 2) throw new InvalidDataException("Missing installed item choices.");
        for (int i = 0; i < children.Length; ++i)
        {
            var leaf = children[i];
            if (leaf.Row.Kind != SlotKind.Entry || leaf.Handler != "use" || leaf.Index != i ||
                leaf.Row.Icon != (i == 0 ? "is_circevil" : "is_circgood") || leaf.Row.Param != i << 16 ||
                leaf.Row.Label.Length == 0 || leaf.Row.Disabled || leaf.Activate == null || leaf.Children != null)
                throw new InvalidDataException($"Unexpected installed choice {leaf.Row}.");
        }
        if (source.Selection != 0) throw new InvalidDataException("A read activated a menu action.");
        Console.WriteLine($"CX item source {parent.Row.Icon} children={string.Join(',', children.Select(c => c.Row.Icon))} activated=0");
    }
}