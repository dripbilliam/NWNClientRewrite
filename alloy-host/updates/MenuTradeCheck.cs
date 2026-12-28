using CX.Framework;
using CX.Alloy.Db;
using CX.Services.Nui;
using CX.Ui;
using NWNAnalog.AlloyHost;
using System.Text.Json;

namespace CX.Services.Radial;

// Same menu source and native slot reads as a real item menu. No window,
// dispatch or edits to service state are needed to query the classifier.
public sealed unsafe partial class RadialService
{
    internal static string[] CheckTrade(MenuActionSource source, delegate* unmanaged<long, int*, int, int> store, JsonElement trade)
    {
        var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        string[] actions = ["buy", "sell", "sell", "buy", "sell", "", "buy", "sell", "sell"];
        try { _ = new MenuTradeInput(source.Source, store); throw new InvalidDataException("Read before admission."); }
        catch (InvalidDataException e) when (e.Message.StartsWith("Invalid or withdrawn")) { }
        NWNAnalog.Upgrade.InventoryEquipmentCheck.OriginalBag(trade.GetProperty("inventory"));
        NWNAnalog.Upgrade.InventoryBackpackCheck.Run(trade.GetProperty("inventory"));
        int i = 0;
        foreach (var item in trade.GetProperty("items").EnumerateArray())
        {
            uint target = item.GetProperty("id").GetUInt32();
            bool open = item.GetProperty("store").GetBoolean();
            bool pending = item.TryGetProperty("pending", out var p) && p.GetBoolean();
            string action = actions[i++];
            var entries = source.Slots(0);
            var input = new MenuTradeInput(source.Source, store);
            if (i is 8 or 9) NWNAnalog.Upgrade.InventoryEquipmentCheck.CheckHead(item, input);
            using var tree = new RadialMenuSource(entries, input);
            var vanilla = RadialTree.BuildItems(tree.Menu);
            if (entries.Length < 2 || vanilla.Length != entries.Length || source.Selection != 0 ||
                entries.Any(x => x.Row.Label.Length == 0 || x.Row.Icon.Length == 0))
                throw new InvalidDataException("Missing installed item actions.");
            foreach (var row in entries) names.Add(row.Row.Icon);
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
        return names.ToArray();
    }

    // Exercise CX's frame scanner and cache on actual installed sheets without a device.
    internal static void CheckTradeFrames(SessionCatalog files, string[] actions, int owner)
    {
        if (TexRegistry.SessionSource != null || ItemArtwork.Standalone || actions.Length == 0)
            throw new InvalidDataException("Unexpected menu catalog owner or empty name set.");
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
        var art = doc.RootElement.GetProperty("bar").GetProperty("tradeArt");
        if (art.GetArrayLength() != 9) throw new InvalidDataException("Missing title items.");
        TexRegistry.SessionSource = files;
        try
        {
            ItemArtwork.BeginStandalone();
            try
            {
                for (int i = 0; i < 2; ++i)
                {
                    int reads = files.RasterReads + files.PltReads;
                    foreach (var name in actions)
                        if (!IconFrames.Read(System.Text.Encoding.ASCII.GetBytes(name + "\0"), false).Known)
                            throw new InvalidDataException($"No CX frame for merchant action {name}.");
                    foreach (var item in art.EnumerateArray())
                    {
                        var title = new NuiItemIcons.IconSource((IconKind)item.GetProperty("kind").GetInt32(),
                            item.GetProperty("width").GetInt32(), item.GetProperty("height").GetInt32(),
                            item.GetProperty("names").Deserialize<string[]>()!, item.GetProperty("rows").Deserialize<int[]>()!);
                        if (!IconFrames.Of(IntPtr.Zero, title).Known)
                            throw new InvalidDataException($"Missing title frame for {title.Names[0]}.");
                        if (title.Kind == IconKind.Armor)
                            foreach (var layer in title.Names)
                            {
                                bool installed = files.StorageKind(layer, 6) != 0;
                                bool known = IconFrames.Read(System.Text.Encoding.ASCII.GetBytes(layer + "\0"), true).Known;
                                if (i == 0) Console.WriteLine($"CX trade armor layer={layer} installed={installed} known={known}");
                                if (installed != known) throw new InvalidDataException($"Incorrect armor frame for {layer}.");
                            }
                    }
                    TexRegistry.CheckCatalogAccess();
                    if (IconFrames.Read("zz_nwna_no_icon\0"u8, false).Known)
                        throw new InvalidDataException("CX found a frame for a missing menu icon.");
                    TexRegistry.CheckCatalogAccess();
                    if ((i == 0 && (files.PltReads == 0 || actions.Any(name =>
                            !files.FrameReads.Contains(name, StringComparer.OrdinalIgnoreCase)))) ||
                        (i != 0 && files.RasterReads + files.PltReads != reads))
                        throw new InvalidDataException("CX menu frame cache failed to retire or reuse installed images.");
                }
            }
            finally { ItemArtwork.EndStandalone(); }
        }
        finally { TexRegistry.SessionSource = null; }
        Console.WriteLine($"CX trade frames owner={owner} headers=9 actions={actions.Length} missing=refused cache=clean");
    }

    // Read the actual Painter commands without asking CX to acquire any textures.
    private static (TexId, int)[] CheckTradeIcons(uint id, RadialAction[] entries, Action present)
    {
        var header = ItemArtwork.FindStandaloneItem(id) ?? throw new InvalidDataException("No active item.");
        var art = _root!.Art;
        var names = entries.Select(e => e.Row.Icon).Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        bool Drawn(uint texture, bool plt)
        {
            if (texture == 0) return false;
            var batch = UiHostService.Windows(_window!.DrawBand);
            foreach (var cmd in batch.Cmds.AsSpan(0, batch.CmdN))
                if (cmd.Tex == texture && cmd.Count >= 6 &&
                    cmd.Kind == (plt ? UiDrawKind.IconPlt : UiDrawKind.Icon)) return true;
            return false;
        }
        bool Shown(TexId tex) => !tex.IsNull && TexRegistry.TryResident(tex, out uint texture, out _) &&
            Drawn(texture, TexRegistry.KindOf(tex) == TexKind.Plt);
        for (int i = 0; i < 8; i++)
        {
            present();
            if (!StandaloneOpen || _root?.Art != art) throw new InvalidDataException("Lost menu during draw.");
            if (!names.All(name => Shown(art.Held(name)))) continue;
            // InventoryStats must observe the menu's existing draw without acquiring a reference.
            foreach (string name in names)
            {
                TexId held = art.Held(name);
                int refs = TexRegistry.GrassCheckReferences(held);
                if (!TexRegistry.TryResident(held, out uint texture, out _) ||
                    (uint)StandaloneTid(name) != texture || TexRegistry.GrassCheckReferences(held) != refs)
                    throw new InvalidDataException($"Wrong menu texture or reference count for {name}.");
            }
            if (header.Kind == IconKind.Armor)
            {
                if (!header.Names.All(name => TexRegistry.SessionSource!.StorageKind(name, 6) != 0
                        ? Drawn(RadialIconsPlt.HeldTexture(name), true)
                        : RadialIconsPlt.HeldState(name) == TexState.Failed)) continue;
            }
            else if (!header.Layers.All(Shown)) continue;
            return names.Select(name => (art.Held(name), TexRegistry.GrassCheckReferences(art.Held(name)))).ToArray();
        }
        throw new InvalidDataException($"CX did not draw all menu textures for {id}, kind={header.Kind}.");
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
                    (TexId Id, int Count)[] holds = [];
                    try
                    {
                        OpenStandaloneItem(id, title, PlayerIdentity.Sep, 64, 64, entries, input);
                        var actual = _menu.Level(0).Items;
                        string expected = enabled ? promoted[i] : "examine";
                        if (!StandaloneOpen || actual.Length != entries.Length + 1 || actual[0].Label != title ||
                            actual[0].IconHandle != (nint)id || actual[1].Disabled || actual[1].Tag is not int index ||
                            entries.Single(e => e.Index == index).Handler != expected || source.Selection != 0)
                            throw new InvalidDataException($"CX merchant order item={id} step={i} expected={expected}.");
                        if (enabled) holds = CheckTradeIcons(id, entries, present);
                    }
                    finally { CloseStandalone(); icons.Remove(id); }
                    if (holds.Length != 0)
                    {
                        try { _ = StandaloneTid(entries[0].Row.Icon); throw new InvalidDataException("Closed menu exposed an icon."); }
                        catch (InvalidOperationException) { }
                    }
                    foreach (var (texture, count) in holds)
                        if (count <= 0 || TexRegistry.GrassCheckReferences(texture) != count - 1)
                            throw new InvalidDataException("Dismissal lost or retained a menu icon reference.");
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