#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Ui;

namespace CX.Services.Inventory;

internal sealed partial class InventoryWindow
{
    // Only the server-disclosed second owner has inspection-only access.
    internal bool AssociateView { get; init; }

    // The carry popup owns the press and the source owns a captured
    // release. Neither identifies which inventory is on top at the drop.
    private InvHit StandaloneDropHit(float x, float y, out bool inside)
    {
        inside = Contains(x, y) && !InventoryService.AssociateHit((int)x, (int)y);
        return inside ? HitTest(x, y) : default;
    }
}

internal sealed partial class InventoryInput
{
    internal uint RepositoryOwner => Repository.Owner;

    internal InventoryWindow NewAssociateView(ReadOnlySpan<int> keys, Action<InvAction> action)
    {
        if (PlayerId == InventoryModel.Invalid || Repository.Owner == PlayerId)
            throw new InvalidOperationException("An associate requires a different admitted owner.");
        var view = new InventoryWindow
        {
            AssociateView = true,
            Word = Word,
            NameOf = ItemName,
            Act = action
        };
        view.BindWindowKeys(keys);
        return view;
    }
}

public sealed unsafe partial class InventoryService
{
    // The registration owns only this disclosure. The player's carry window,
    // gold prompt and equipment warm-up never attach to it.
    private sealed class AssociatePanel
    {
        internal readonly InventoryInput Source;
        internal readonly InventoryWindow View;
        internal readonly Window Surface;
        internal readonly ScaleState Scale = new("inventory.associate");
        private readonly Func<int> _sequence;
        private readonly Func<int, int, bool> _arrived;
        private readonly Action<int, int> _prune;
        private readonly Action<int, long> _ask;
        private int _since;

        internal AssociatePanel(InventoryInput source, ReadOnlySpan<int> keys)
        {
            Source = source;
            View = source.NewAssociateView(keys, Action);
            View.Targeting = _inv.Targeting;
            View.EngineDragging = _inv.EngineDragging;
            View.Mover.SnapNeighbours = true;
            _sequence = () => source.Sequences.Bag;
            _arrived = source.BagArrived;
            _prune = source.PruneBagPage;
            _ask = Ask;
            uint owner = source.RepositoryOwner;
            Surface = NewWindow(View);
            // The hidden-HUD reveal belongs only to the controlled player.
            Surface.DrawContent = () => { if (GameGate.InGame) Draw(View, Surface, Scale); };
            Surface.DrawOver = () => { if (GameGate.InGame) DrawTip(View, Scale); };
            BindSearchFocus(View, Surface);
            Surface.PanelTarget = () => owner;
            Surface.ServerOpened = () => Scale.OpenedByServer;
            Surface.OnPanelDisabled = () => { if (View.Open) Close(View, Surface, notify: true); };
        }

        internal int Fill()
        {
            Source.Fill(View.Model);
            View.Model.ArmorClass = Source.ArmorClass;
            View.Model.MaxWeight = Source.MaxWeight;
            return Source.Sequences.Equip;
        }

        internal void Ask(int page, long now)
            => AskBag(View.Model, page, now, Source.SelectPanel, _sequence, out _since);

        internal void Stream(long now) => BagStream(View, now, _since, _arrived, _prune, _ask);

        private void Action(InvAction action)
        {
            RequireAssociate(View);
            switch (action.Kind)
            {
                case InvActKind.Close:
                case InvActKind.CloseLoot:
                    Close(View, Surface, notify: true);
                    break;
                case InvActKind.Refresh:
                    Refresh(View);
                    break;
                default:
                    throw new InvalidOperationException($"Unexpected associate inventory request {action.Kind}.");
            }
        }
    }

    private static AssociatePanel? _associate;
    internal static InventoryWindow? AssociateWindow => _associate?.View;

    private static AssociatePanel RequireAssociate(InventoryWindow? view)
    {
        if (_associate is not { } other || other.View != view || PanelInput is not { } player ||
            !player.HasPlayerRepository || other.Source.PlayerId != player.PlayerId)
            throw new InvalidOperationException("Retired associate inventory.");
        return other;
    }

    internal static void AttachAssociate(InventoryInput input, ReadOnlySpan<int> keys)
    {
        if (_associate != null || PanelInput is not { } player || !player.HasPlayerRepository ||
            input.PlayerId != player.PlayerId || input.Status == null || input.SelectPanel == null ||
            input.Word == null)
            throw new InvalidOperationException("Invalid or duplicate associate inventory.");
        _associate = new AssociatePanel(input, keys);
    }

    internal static void SetAssociateVisible(bool show, bool notify)
    {
        var other = RequireAssociate(AssociateWindow);
        SetVisible(other.View, other.Surface, other.Scale, show, notify);
    }

    internal static void StreamAssociate(InventoryWindow view, long now) => RequireAssociate(view).Stream(now);

    internal static bool AssociateHit(int x, int y) =>
        _associate is { } other && UiHost.HitTest(x, y) == other.Surface;

    internal static void ReleaseAssociate()
    {
        if (_associate is not { } other) return;
        _associate = null;
        other.View.Hide();
        SyncKeyboard(other.View, other.Surface);
        UiHost.Unregister(other.Surface);
        other.Surface.DrawContent = other.Surface.DrawOver = null;
        TextRig.ReleaseInventoryFaces(other.Scale.Owner);
        other.View.Act = null;
        other.View.NameOf = null;
        other.Source.Status = null!;
        other.Source.SelectPanel = null!;
    }
}
#endif