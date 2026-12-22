using CX.Services.Nui;
using CX.Services.Radial;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // A GE equipment record can be known to the client without being in
    // either inventory. Retain its identity only while the wearer, slot,
    // item admission and original appearance all still match.
    private sealed record WornItem(Body Wearer, long OwnerNative, long OwnerKnown,
        long ItemNative, long ItemKnown, uint Slot, InventoryAppearance Appearance)
    {
        internal RadialIcons.ItemIconSource? Icon;
        internal bool Used;

        internal bool Matches(Body body, in NuiWornInput input) =>
            ReferenceEquals(body, Wearer) && OwnerNative == input.OwnerNative && OwnerKnown == input.OwnerKnown &&
            ItemNative == input.ItemNative && ItemKnown == input.ItemKnown && Slot == input.Slot &&
            Appearance.BaseItem == input.BaseItem && Appearance.Gender == input.Gender &&
            input.ModelWords.SequenceEqual(Appearance.Models) && input.ColorBytes.SequenceEqual(Appearance.Colors);
    }

    private readonly Dictionary<uint, WornItem> _nuiWorn = new();

    internal InventoryAppearance? NuiWornAppearance(uint item) => _nuiWorn.GetValueOrDefault(item)?.Appearance;

    internal bool NuiItemDisclosed(uint item, ChatConnection? chat)
    {
        if (Inventory?.Input.Items.ContainsKey(item) == true ||
            AssociateInventory?.Input.Items.ContainsKey(item) == true)
        {
            WithdrawNuiEquipment(item);
            return true;
        }

        if (chat == null || !chat.TryNuiWorn(item, out var input) ||
            AdmittedNuiCreature(input.Owner, chat) is not { } body)
        {
            WithdrawNuiEquipment(item);
            return false;
        }

        if (!_nuiWorn.TryGetValue(item, out var old) || !old.Matches(body, input))
        {
            WithdrawNuiEquipment(item);
            _nuiWorn[item] = old = new WornItem(body, input.OwnerNative, input.OwnerKnown,
                input.ItemNative, input.ItemKnown, input.Slot,
                new InventoryAppearance(input.BaseItem, checked((byte)input.Gender),
                    input.ModelWords.ToArray(), input.ColorBytes.ToArray()));
        }
        return !_readingNuiImage || SupplyWornIcon(chat, item, old);
    }

    // Only publish artwork when CX asks for an @item image. A model lookup
    // uses the same disclosure check, but needs no icon or palette lifetime.
    private PlayerItemIcons? _wornIcons;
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

    private bool SupplyWornIcon(ChatConnection chat, uint item, WornItem record)
    {
        // An icon may change independently of its mesh (properties or part
        // dyes), and an earlier inventory can have used this same number.
        var source = chat.WornIcon(item, record.Appearance.Gender, out bool rotate);
        if (source == null) return false;
        var icon = record.Icon;
        if (icon == null || !ReferenceEquals(icon, RadialIcons.FindStandaloneItem(item)) ||
            icon.Kind != source.Kind || icon.Width != source.Width || icon.Height != source.Height ||
            icon.CanRotate != rotate || !icon.Names.AsSpan().SequenceEqual(source.Names) ||
            !icon.Rows.AsSpan().SequenceEqual(source.Rows))
        {
            _wornIcons ??= new PlayerItemIcons(this);
            _wornIcons.Set(item, source.Kind, source.Width, source.Height, rotate, source.Names, source.Rows);
            record.Icon = RadialIcons.FindStandaloneItem(item)
                ?? throw new InvalidOperationException("Missing NUI equipment icon.");
        }
        record.Used = true;
        return true;
    }

    internal bool NuiWornIconCurrent(uint item) =>
        _nuiWorn.GetValueOrDefault(item)?.Icon is { } icon && ReferenceEquals(icon, RadialIcons.FindStandaloneItem(item));

    private void WithdrawNuiEquipment(uint item)
    {
        if (_nuiWorn.Remove(item, out var record) && record.Icon != null) _wornIcons!.Remove(item);
    }

    internal void SweepNuiEquipmentIcons(bool release = false)
    {
        if (_wornIcons == null) return;
        bool retained = false;
        foreach (var (item, record) in _nuiWorn)
        {
            if (record.Icon == null) continue;
            if (record.Used && !release) retained = true;
            else
            {
                _wornIcons.Remove(item);
                record.Icon = null;
            }
            record.Used = false;
        }
        if (retained) return;
        _wornIcons.Dispose();
        _wornIcons = null;
    }

    private void ReleaseNuiEquipment(Body body)
    {
        foreach (var (item, record) in _nuiWorn)
            if (ReferenceEquals(body, record.Wearer)) WithdrawNuiEquipment(item);
    }
}
