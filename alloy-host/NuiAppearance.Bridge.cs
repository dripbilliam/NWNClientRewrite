#if NWNANALOG_STANDALONE
namespace CX.Services.Nui;

internal static unsafe partial class NuiModelView
{
    // A row belongs to the current module, even when no player is present.
    // Its source supplies the game's bare body and cells for CX's framing.
    internal interface IAppearanceTable
    {
        int AppearanceRows();
        string? AppearanceCell(int row, string column);
        string? AppearanceBody(int row);
        string? AppearanceIdle(int row);
        IViewport? OpenBlank(int row, string model, int width, int height,
            NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet,
            NuiModelGear.Dressing? armor);
    }

    private static Func<IAppearanceTable?>? _appearanceSource;
    internal static IAppearanceTable? CurrentAppearance => _appearanceSource?.Invoke();
}
#endif