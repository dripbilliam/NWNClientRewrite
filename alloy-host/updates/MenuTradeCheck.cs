using CX.Framework;
using NWNAnalog.AlloyHost;
using System.Text.Json;

namespace CX.Services.Radial;

// Same menu source and native slot reads as a real item menu. No window,
// dispatch or edits to service state are needed to query the classifier.
public sealed unsafe partial class RadialService
{
    internal static void CheckTrade(MenuActionSource source, delegate* unmanaged<long, int*, int, int> store, JsonElement trade)
    {
        string[] actions = ["buy", "sell", "sell", "buy", "sell", "", "buy", "sell", "sell"];
        try { _ = new MenuTradeInput(source.Source, store); throw new InvalidDataException("Read before admission."); }
        catch (InvalidDataException e) when (e.Message.StartsWith("Invalid or withdrawn")) { }
        int i = 0;
        foreach (var item in trade.GetProperty("items").EnumerateArray())
        {
            uint target = item.GetProperty("id").GetUInt32();
            bool open = item.GetProperty("store").GetBoolean();
            bool pending = item.TryGetProperty("pending", out var p) && p.GetBoolean();
            string action = actions[i++];
            var entries = source.Slots(0);
            var input = new MenuTradeInput(source.Source, store);
            using var tree = new RadialMenuSource(entries, input);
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
            bool storeOpen = RustHost.StoreIsOpen(tree.Menu);
            bool equipped = RustHost.StoreIsEquipped(target, tree.Menu);
            Console.WriteLine($"CX trade item={target} action={action} pending={pending} open={open}/{storeOpen} worn={equipped} slot={tradeSlot}");
            if (tradeSlot != (entry == null || pending ? -1 : entry.Index) || storeOpen != open ||
                equipped != (item.GetProperty("channel").GetString() == "I") ||
                (entry != null && RustHost.StoreTradeRadialFnKind(slot) != (action == "buy" ? 1 : 2)))
                throw new InvalidDataException("Incorrect CX merchant, handler or equipment input.");
            if (entry != null)
            {
                if (RustHost.StoreTradeRadialFnKind(slot with { EntryName = "open" }) != 0 ||
                    RustHost.StoreTradeRadialFnKind(slot with { EntryName = "sell-more" }) != 0)
                    throw new InvalidDataException("Matched a label, icon or partial name.");
                var sameSlot = entry with { Handler = "open" };
                using var other = new RadialMenuSource([sameSlot], input);
                if (FindTradeSlot(other.Menu) != -1) throw new InvalidDataException("Matched by slot.");
            }
            if (i is 8 or 9 && (input.Worn[0] != target || input.HeadKnown != 1 ||
                input.HeadSlot != (i == 8 ? 1u : uint.MaxValue)))
                throw new InvalidDataException("Helmet attachment and confirmed GI slot were conflated.");
            if (i is 1 or 2 or 7 or 9)
            {
                var pinned = new RadialPin { Root = RootKind.Item, Path = [tradeSlot] };
                if (HasUserRuleForSlot([], null, tradeSlot) || !HasUserRuleForSlot([pinned], null, tradeSlot) ||
                    !HasUserRuleForSlot([], [pinned], tradeSlot) ||
                    PromoteTradeRow(vanilla, tradeSlot)[0].Tag is not int top || top != tradeSlot)
                    throw new InvalidDataException("CX trade row or user preference check failed.");
            }
            tree.Dispose();
            try { _ = RustHost.StoreIsOpen(tree.Menu); throw new InvalidDataException("Retained store facts."); }
            catch (ObjectDisposedException) { }
        }
        if (i != actions.Length || RustHost.StoreIsOpen() || source.Selection != 0)
            throw new InvalidDataException("Incomplete merchant test or an unexpected side effect.");
        Console.WriteLine("CX trade checks roots=9 worn=2 detachedHead=clean pending=2 sameSlot=refused withdrawal=clean");
    }

    // The composed root must go through OpenCascade and ItemsFor. Verify the
    // actual first action after the item's header, with the option on and off.
    internal static void CheckTradeOrder(PlayerItemIcons icons, JsonElement art, Action present)
    {
        var source = NWNAnalog.Upgrade.MenuActionCheck.Source!;
        var read = NWNAnalog.Upgrade.MenuActionCheck.Store!;
        string[] promoted = ["buy", "sell", "examine", "examine", "examine", "examine", "buy", "examine", "sell"];
        if (art.GetArrayLength() != promoted.Length) throw new InvalidDataException("Missing trade artwork.");
        bool before = RadialKnobs.PromoteTrade.V;
        try
        {
            foreach (bool enabled in new[] { true, false })
            {
                RadialKnobs.PromoteTrade.SetTransient(enabled);
                int i = 0;
                foreach (var item in art.EnumerateArray())
                {
                    uint id = item.GetProperty("id").GetUInt32();
                    string title = item.GetProperty("title").GetString()!;
                    icons.Set(id, (IconKind)item.GetProperty("kind").GetInt32(),
                        item.GetProperty("width").GetInt32(), item.GetProperty("height").GetInt32(),
                        item.GetProperty("rotate").GetInt32() != 0, item.GetProperty("names").Deserialize<string[]>()!,
                        item.GetProperty("rows").Deserialize<int[]>()!);
                    var input = read();
                    var entries = source.Slots(0);
                    try
                    {
                        OpenStandaloneItem(id, title, PlayerIdentity.Sep, 64, 64, entries, input);
                        var actual = _menu.Level(0).Items;
                        string expected = enabled ? promoted[i] : "examine";
                        if (!StandaloneOpen || actual.Length != entries.Length + 1 || actual[0].Label != title ||
                            actual[0].IconHandle != (nint)id || actual[1].Disabled || actual[1].Tag is not int index ||
                            entries.Single(e => e.Index == index).Handler != expected || source.Selection != 0)
                            throw new InvalidDataException($"CX merchant order item={id} step={i} expected={expected}.");
                        if (enabled) present();
                    }
                    finally { CloseStandalone(); icons.Remove(id); }
                    if (StandaloneOpen || ItemArtwork.FindStandaloneItem(id) != null || source.Selection != 0)
                        throw new InvalidDataException("Trade root survived dismissal or fired during inspection.");
                    ++i;
                }
            }
        }
        finally { RadialKnobs.PromoteTrade.SetTransient(before); }
        Console.WriteLine("CX trade window promoted=4 ordinary=5 disabled=9 headers=18 released=clean");
    }
}