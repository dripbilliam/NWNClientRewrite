using CX.Alloy.Db;
using CX.Services.Nui;
using CX.Services.Radial;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Items outside both inventories belong to their current world body.
    // For equipment this is the wearer. A loose item has its own body.
    private sealed record WorldItem(Body SourceBody, long OwnerNative, long OwnerKnown,
        long ItemNative, long ItemKnown, uint Slot, InventoryAppearance Appearance)
    {
        internal ItemArtwork.ItemIconSource? Icon;
        internal bool Used;

        internal bool Matches(Body body, in NuiWorldItemInput input) =>
            ReferenceEquals(body, SourceBody) && OwnerNative == input.OwnerNative && OwnerKnown == input.OwnerKnown &&
            ItemNative == input.ItemNative && ItemKnown == input.ItemKnown && Slot == input.Slot &&
            Appearance.BaseItem == input.BaseItem && Appearance.Gender == input.Gender &&
            input.ModelWords.SequenceEqual(Appearance.Models) && input.ColorBytes.SequenceEqual(Appearance.Colors);
    }

    private readonly Dictionary<uint, WorldItem> _nuiWorldItems = new();

    internal InventoryAppearance? NuiWorldItemAppearance(uint item) => _nuiWorldItems.GetValueOrDefault(item)?.Appearance;

    private Body? AdmittedNuiItemSource(uint item, in NuiWorldItemInput input, ChatConnection chat)
    {
        if (input.Slot != 0) return AdmittedNuiCreature(input.Owner, chat);
        if (!_actors.TryGetValue(item, out var body) || !body.IsItem || !body.Posed ||
            body.AdmissionOpen || _incompleteActors.Contains(item) || !SceneDb.Objects.Valid(body.Root) ||
            SceneDb.ObjScene[body.Root.Index] != Scene) return null;
        return body;
    }

    // Disclosure and the 3D copy must consult the same current membership.
    internal InventoryConnection? NuiItemInventory(uint item)
    {
        if (Inventory?.Input.Items.ContainsKey(item) == true) return Inventory;
        return AssociateInventory?.Input.Items.ContainsKey(item) == true ? AssociateInventory : null;
    }

    internal bool NuiItemDisclosed(uint item, ChatConnection? chat)
    {
        if (NuiItemInventory(item) != null)
        {
            WithdrawNuiEquipment(item);
            return true;
        }

        if (chat == null || !chat.TryNuiWorldItem(item, out var input) ||
            AdmittedNuiItemSource(item, input, chat) is not { } body)
        {
            WithdrawNuiEquipment(item);
            return false;
        }

        if (!_nuiWorldItems.TryGetValue(item, out var old) || !old.Matches(body, input))
        {
            WithdrawNuiEquipment(item);
            _nuiWorldItems[item] = old = new WorldItem(body, input.OwnerNative, input.OwnerKnown,
                input.ItemNative, input.ItemKnown, input.Slot,
                new InventoryAppearance(item, input.BaseItem, checked((byte)input.Gender),
                    input.ModelWords.ToArray(), input.ColorBytes.ToArray()));
        }
        return !_readingNuiImage || SupplyWorldItemIcon(chat, item, old);
    }

    // Only publish artwork when CX asks for an @item image. A model lookup
    // uses the same disclosure check, but needs no icon or palette lifetime.
    private PlayerItemIcons? _worldItemIcons;
    private bool _readingNuiImage;

    internal static NuiItemIcons.StandaloneImage? LoadNuiImage(nint context, string key,
        NuiItemIcons.StandaloneImage? held)
    {
        var area = LiveClient.FrameArea;
        if (area == null) return NuiItemIcons.LoadStandalone(context, key, held);
        if (area._readingNuiImage) throw new InvalidOperationException("Nested NUI item image lookup.");
        area._readingNuiImage = true;
        try { return NuiItemIcons.LoadStandalone(context, key, held); }
        finally { area._readingNuiImage = false; }
    }

    private bool SupplyWorldItemIcon(ChatConnection chat, uint item, WorldItem record)
    {
        // An icon may change independently of its mesh (properties or part
        // dyes), and an earlier inventory can have used this same number.
        var source = chat.WorldItemIcon(item, record.Appearance.Gender, out bool rotate);
        if (source == null) return false;
        var icon = record.Icon;
        if (icon == null || !ReferenceEquals(icon, ItemArtwork.FindStandaloneItem(item)) ||
            icon.Kind != source.Kind || icon.Width != source.Width || icon.Height != source.Height ||
            icon.CanRotate != rotate || !icon.Names.AsSpan().SequenceEqual(source.Names) ||
            !icon.Rows.AsSpan().SequenceEqual(source.Rows))
        {
            _worldItemIcons ??= new PlayerItemIcons(this);
            _worldItemIcons.Set(item, source.Kind, source.Width, source.Height, rotate, source.Names, source.Rows);
            record.Icon = ItemArtwork.FindStandaloneItem(item)
                ?? throw new InvalidOperationException("Missing NUI world item icon.");
        }
        record.Used = true;
        return true;
    }

    internal bool NuiWorldItemIconCurrent(uint item) =>
        _nuiWorldItems.GetValueOrDefault(item)?.Icon is { } icon && ReferenceEquals(icon, ItemArtwork.FindStandaloneItem(item));

    private void WithdrawNuiEquipment(uint item)
    {
        if (_nuiWorldItems.Remove(item, out var record) && record.Icon != null) _worldItemIcons!.Remove(item);
    }

    internal void SweepNuiEquipmentIcons(bool release = false)
    {
        if (_worldItemIcons == null) return;
        bool retained = false;
        foreach (var (item, record) in _nuiWorldItems)
        {
            if (record.Icon == null) continue;
            if (record.Used && !release) retained = true;
            else
            {
                _worldItemIcons.Remove(item);
                record.Icon = null;
            }
            record.Used = false;
        }
        if (retained) return;
        _worldItemIcons.Dispose();
        _worldItemIcons = null;
    }

    private void ReleaseNuiEquipment(Body body)
    {
        foreach (var (item, record) in _nuiWorldItems)
            if (ReferenceEquals(body, record.SourceBody)) WithdrawNuiEquipment(item);
    }
}
