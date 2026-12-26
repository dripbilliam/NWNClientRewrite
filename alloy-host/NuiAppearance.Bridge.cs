#if NWNANALOG_STANDALONE
namespace CX.Services.Nui;

internal static unsafe partial class NuiModelView
{
    // A row belongs to the current module, even when no player is present.
    // Its source supplies the game's bare body and cells for CX's framing.
    internal interface IAppearanceTable
    {
        int AppearanceRows();
        int VisualEffectRows();
        string? AppearanceCell(int row, string column);
        string? AppearanceBody(int row);
        string? AppearanceIdle(int row);
        IViewport? OpenBlank(int row, string model, int width, int height,
            NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet,
            NuiModelGear.Dressing? armor);
    }

    private sealed partial class ViewData
    {
        public IAppearanceTable? AppearanceSource;
    }

    private static bool OpenAppearance(ViewData v, bool idle)
    {
        try { return MountAppearance(v, idle); }
        finally { ReleaseUnbuiltHands(v); }
    }

    private static bool MountAppearance(ViewData v, bool idle)
    {
        int row = v.Tgt.Row;
        var source = v.AppearanceSource;
        if (source == null || !NuiModelTarget.AppearanceKnown(row))
        {
            Refuse(v.Key, "target", $"app:{row}", "appearance row unavailable");
            return false;
        }
        // The game supplies the blank record's root. Keep the parsed
        // appearance row for CX's own framing, light and animation.
        string? model = source.AppearanceBody(row);
        if (model == null || !NuiModelTarget.ValidResRef(model))
        {
            Refuse(v.Key, "target", $"app:{row}", "no complete body model");
            return false;
        }
        var hands = v.Slot.Gear.Input;
        if (!OpenMounted(v, source.OpenBlank(row, model, v.W, v.H, hands?.Right, hands?.Left, hands?.Helmet,
                MountedDressing(v)))) return false;
        return !idle || StartIdle(v, source.AppearanceIdle(row));
    }

    private static Func<IAppearanceTable?>? _appearanceSource;
    internal static IAppearanceTable? CurrentAppearance => _appearanceSource?.Invoke();
}
#endif