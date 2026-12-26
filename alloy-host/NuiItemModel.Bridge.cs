#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;

namespace CX.Services.Nui;

internal static unsafe partial class NuiItemIcons
{
    internal static bool HasModelInputs(nint context) =>
        context != 0 && context == _owner && NuiFlush.OwnsStandalone(context) && _looks != null;

    internal static ILookInput? ModelInputs(nint context) => HasModelInputs(context) ? _looks!() : null;
}

internal static unsafe partial class NuiModelView
{
    internal interface IPieceViewport : IViewport
    {
        ReadOnlySpan<DbId> ItemPieces { get; }
    }

    private static bool OpenItem(ViewData v)
    {
        var input = NuiItemIcons.ModelInputs(v.WindowContext);
        if (input == null) return false;
        var load = new NuiItemIcons.ModelLoad(input, v.W, v.H);
        NuiModelTarget.NewItemModel(v.Tgt.Text, out _, load);
        if (load.Viewport == null && load.Reason.Length != 0)
            Refuse(v.Key, "target", Policy(v.Key, "target", ""), load.Reason);
        return OpenMounted(v, load.Viewport);
    }
}
#endif