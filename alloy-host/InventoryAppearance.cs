namespace NWNAnalog.AlloyHost;

internal sealed record InventoryAppearance(uint ItemId, int BaseItem, byte Gender, ushort[] Models, byte[] Colors)
    : CX.Services.Nui.NuiItemIcons.IKnownItem
{
    // The publisher withdraws a replaced admission before sending the next
    // item with the same ID. Movement and stack changes keep this identity.
    internal static void Publish(Dictionary<uint, InventoryAppearance> appearances, uint item, int baseItem, int gender,
        ReadOnlySpan<int> models, ReadOnlySpan<int> colors)
    {
        if (gender == -1 || models.IsEmpty)
        {
            appearances.Remove(item);
            return;
        }
        byte disclosed = checked((byte)gender);
        Span<ushort> parts = stackalloc ushort[models.Length];
        Span<byte> dyes = stackalloc byte[colors.Length];
        for (int i = 0; i < models.Length; ++i) parts[i] = checked((ushort)models[i]);
        for (int i = 0; i < colors.Length; ++i) dyes[i] = checked((byte)colors[i]);
        if (appearances.TryGetValue(item, out var old) && old.BaseItem == baseItem && old.Gender == disclosed &&
            parts.SequenceEqual(old.Models) && dyes.SequenceEqual(old.Colors)) return;
        appearances[item] = new InventoryAppearance(item, baseItem, disclosed, parts.ToArray(), dyes.ToArray());
    }
}