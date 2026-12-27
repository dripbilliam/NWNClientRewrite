using CX.Framework;
using NWNAnalog.AlloyHost;
using System.Text.Json;

namespace CX.Services.Radial;

// Same menu source and native slot reads as a real item menu. No window,
// dispatch or edits to service state are needed to query the classifier.
public sealed unsafe partial class RadialService
{
    internal static void CheckTrade(MenuActionSource source, JsonElement trade)
    {
        string[] actions = ["buy", "sell", "sell", "buy", "sell", "", "buy"];
        int i = 0;
        foreach (var item in trade.GetProperty("items").EnumerateArray())
        {
            uint target = item.GetProperty("id").GetUInt32();
            bool open = item.GetProperty("store").GetBoolean();
            bool pending = item.TryGetProperty("pending", out var p) && p.GetBoolean();
            string action = actions[i++];
            var entries = source.Slots(0);
            using var tree = new RadialMenuSource(entries);
            var vanilla = RadialTree.BuildItems(tree.Menu);
            if (entries.Length < 2 || vanilla.Length != entries.Length || source.Selection != 0 ||
                entries.Any(x => x.Row.Label.Length == 0 || x.Row.Icon.Length == 0))
                throw new InvalidDataException("Missing installed item actions.");
            var entry = entries.SingleOrDefault(x => x.Handler is "buy" or "sell");
            if ((entry?.Handler ?? "") != action || (entry?.Row.Disabled ?? false) != pending)
                throw new InvalidDataException($"Wrong action for item {target}.");
            var slot = entry == null ? default : RadialTree.ReadSlot(tree.Menu, entry.Index);
            if (entry != null && (slot.EntryName != action || slot.Fn != 0 || slot.Kind != SlotKind.Entry))
                throw new InvalidDataException("Missing trade action name.");
            int tradeSlot = FindTradeSlot(tree.Menu);
            bool storeOpen = RustHost.StoreIsOpen();
            bool equipped = RustHost.StoreIsEquipped(target);
            Console.WriteLine($"CX trade item={target} action={action} pending={pending} open={open}/{storeOpen} worn={equipped} slot={tradeSlot}");
            if (tradeSlot != -1 || storeOpen || equipped)
                throw new InvalidDataException("Original game trade lookup unexpectedly resolved standalone input.");
        }
        if (i != actions.Length) throw new InvalidDataException("Incomplete merchant test.");
    }
}