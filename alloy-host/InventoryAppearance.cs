using IKnownItem = CX.Services.Nui.NuiItemIcons.IKnownItem;

namespace NWNAnalog.AlloyHost;

internal sealed record InventoryAppearance(uint ItemId, int BaseItem, byte Gender, ushort[] Models, byte[] Colors)
    : IKnownItem
{
    // Keep the packet arrays for disclosure comparisons. MintCopy reads the
    // fixed native item layout even for single-part and composite models.
    // Only expand complete packet shapes. CX still rejects incomplete data.
    ushort[] IKnownItem.Models { get; } =
        (Models.Length, Colors.Length) is (1, 0 or 6) or (3, 0) ? NativeModels(Models) : Models;
    byte[] IKnownItem.Colors { get; } =
        Colors.Length == 0 && Models.Length is 1 or 3 ? new byte[6] : Colors;

    private static ushort[] NativeModels(ushort[] words)
    {
        var models = new ushort[19];
        words.CopyTo(models, 0);
        return models;
    }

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