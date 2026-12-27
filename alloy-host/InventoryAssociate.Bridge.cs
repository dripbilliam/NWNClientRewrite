#if NWNANALOG_STANDALONE
namespace CX.Services.Inventory;

internal sealed partial class InventoryWindow
{
    // Only the server-disclosed second owner has inspection-only access.
    internal bool AssociateView { get; init; }
}

internal sealed partial class InventoryInput
{
    internal InventoryWindow NewAssociateView(ReadOnlySpan<int> keys, Action<InvAction> action)
    {
        if (PlayerId == InventoryModel.Invalid || Repository.Owner == PlayerId)
            throw new InvalidOperationException("An associate requires a different admitted owner.");
        var view = new InventoryWindow
        {
            AssociateView = true,
            Word = Word,
            NameOf = oid => Items.TryGetValue(oid, out var item) ? item.Name : "",
            Act = action
        };
        view.BindWindowKeys(keys);
        return view;
    }
}
#endif