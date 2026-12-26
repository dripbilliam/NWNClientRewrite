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

    private sealed partial class ViewData
    {
        internal uint? ItemId;
        internal NuiItemIcons.IKnownItem? ItemOwner;
    }

    // Policy may be unchanged while the server withdraws, replaces or
    // first discloses an item. A literal look has no inventory owner.
    private static bool CurrentItem(ViewData view) =>
        view.ItemId is not { } id || (view.Tgt.Kind == TargetKind.Item &&
            ReferenceEquals(view.ItemOwner, NuiItemIcons.Known(view.WindowContext, id)));

    private static void ForgetItem(ViewData view)
    {
        view.ItemId = null;
        view.ItemOwner = null;
    }

    private static bool OpenItem(ViewData v)
    {
        var input = NuiItemIcons.ModelInputs(v.WindowContext);
        if (input == null) return false;
        var load = new NuiItemIcons.ModelLoad(input, v.W, v.H, id => NuiItemIcons.Known(v.WindowContext, id));
        NuiModelTarget.NewItemModel(v.Tgt.Text, out _, load);
        v.ItemId = load.ClientId;
        v.ItemOwner = load.Owner;
        if (load.Viewport == null && load.Reason.Length != 0)
            Refuse(v.Key, "target", Policy(v.Key, "target", ""), load.Reason);
        return OpenMounted(v, load.Viewport);
    }
}
#endif