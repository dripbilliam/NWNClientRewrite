using CX.Services.Radial;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class MenuPinCheck
{
    internal static string[] Run(MenuActionSource menu,
        delegate* unmanaged<long, uint, byte*, long, int, int, int, int, int, int, int> callback, delegate* unmanaged<long, int*, int, int> store)
    {
        using var players = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(
            Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        uint player = players.RootElement.EnumerateArray().Single(record => record.TryGetProperty("withdrawn", out _))
            .GetProperty("facts").GetProperty("playerOid").GetUInt32();
        var pin = new RadialPin();
        foreach (uint invalid in new[] { 0u, CX.Services.Inventory.InventoryModel.Invalid })
        {
            try { menu.BindSelf(invalid, callback); throw new InvalidDataException("Accepted missing player."); }
            catch (ArgumentOutOfRangeException e) when (e.ParamName == "actor") { }
        }
        menu.BindSelf(player, callback);
        var first = MenuSelfInput.Current ?? throw new InvalidDataException("Missing actor input.");
        try
        {
            try { menu.BindSelf(player, callback); throw new InvalidDataException("Duplicate menu binding."); }
            catch (InvalidOperationException e) when (e.Message.Contains("Duplicate self")) { }
            var entries = menu.Slots(0);
            using var tree = new RadialMenuSource(entries);
            var leaves = RadialTree.BuildItems(tree.Menu);
            if (entries.Length != 5 || leaves.Length != entries.Length ||
                leaves.Any(x => string.IsNullOrWhiteSpace(x.Label) || x.Disabled || x.HasChildren))
                throw new InvalidDataException("Missing installed creature commands.");
            foreach (var entry in entries)
            {
                var leaf = RadialTree.ReadSlot(tree.Menu, entry.Index);
                string token = RadialPins.FnToken(leaf);
                string? self = SelfActions.KeyOf(leaf);
                if (entry.Handler != "creature:chat" || leaf.Kind != SlotKind.Entry || leaf.Fn != 0 ||
                    token != entry.Handler || !SelfActions.Ready || self != "self:chat" ||
                    SelfActions.KeyOf(leaf with { EntryName = "spell:chat" }) != null ||
                    SelfActions.KeyOf(leaf with { EntryName = "power" }) != null ||
                    SelfActions.KeyOf(leaf with { Kind = SlotKind.Creator }) != null)
                    throw new InvalidDataException($"Wrong native command identity {token}/{self}.");

                var saved = new RadialPin { Root = RootKind.Creature, Path = [5, entry.Index], Fn = token,
                    Param = leaf.Param, Icon = leaf.Icon, Label = leaf.Label };
                var (loaded, bad) = RadialPins.Parse(RadialPins.Format([saved]).ToArray());
                if (bad != 0 || loaded.Count != 1 || !RadialPins.Validate(loaded[0], leaf) ||
                    !RadialPins.Validate(loaded[0], leaf with { Param = leaf.Param ^ RadialPins.TransientBit }) ||
                    RadialPins.Validate(loaded[0], leaf with { Param = leaf.Param ^ 1 }) ||
                    RadialPins.Validate(loaded[0], leaf with { EntryName = "creature:mode" }) ||
                    RadialPins.Validate(loaded[0], leaf with { Kind = SlotKind.Creator }))
                    throw new InvalidDataException("CX persisted command validation failed.");

                saved.Root = RootKind.Door;
                saved.Fn = self;
                pin = RadialPins.Parse(RadialPins.Format([saved]).ToArray()).Rows.Single();
                if (!pin.IsSelf || pin.Icon != leaf.Icon || pin.Label != leaf.Label ||
                    !SelfActions.Resolve(pin, out bool valid) || !valid || menu.Selection != 0)
                    throw new InvalidDataException("CX lost self command or fired on resolve.");
                if (!SelfActions.Fire(pin) || menu.Selection != -2)
                    throw new InvalidDataException("Missing self command receipt.");
                menu.Selection = 0;
                Console.WriteLine($"CX pin slot={entry.Index} token={token} self={self} stored=True validated=True");
            }
            var unknown = new RadialPin { Fn = "self:unknown" };
            if (SelfActions.Resolve(unknown, out _) || SelfActions.Fire(unknown))
                throw new InvalidDataException("Unknown self action sent.");
            long savedParam = pin.Param;
            pin.Param = -1;
            if (!SelfActions.Resolve(pin, out bool allowed) || allowed || SelfActions.Fire(pin) || menu.Selection != 0)
                throw new InvalidDataException("Rejected player action produced a receipt.");
            pin.Param = savedParam;
        }
        finally { menu.UnbindSelf(); }
        if (SelfActions.Ready || SelfActions.Resolve(pin, out _) || SelfActions.Fire(pin) || menu.Selection != 0)
            throw new InvalidDataException("Withdrawn actor retained.");
        menu.BindSelf(player, callback);
        try
        {
            first.Dispose();
            if (first.Request("chat", pin.Param, true) || !SelfActions.Resolve(pin, out bool valid) ||
                !valid || menu.Selection != 0)
                throw new InvalidDataException("Old binding displaced a fresh admission.");

            var spells = menu.Slots(0);
            using var tree = new RadialMenuSource(spells);
            if (spells.Length != 2 || spells[0].Row.Disabled || !spells[1].Row.Disabled)
                throw new InvalidDataException("Missing permitted or denied player spell.");
            foreach (var spell in spells)
            {
                var slot = RadialTree.ReadSlot(tree.Menu, spell.Index);
                string? self = SelfActions.KeyOf(slot);
                if (self != "self:cast" || RadialPins.FnToken(slot) != "spell:cast")
                    throw new InvalidDataException("Spell lost its handler class.");
                var choice = new RadialPin { Fn = self, Param = slot.Param, Root = RootKind.Placeable,
                    Path = [spell.Index], Icon = slot.Icon, Label = slot.Label };
                var restored = RadialPins.Parse(RadialPins.Format([choice]).ToArray()).Rows.Single();
                if (!SelfActions.Resolve(restored, out bool canCast) || canCast == slot.Disabled ||
                    menu.Selection != 0 || SelfActions.Fire(restored) != canCast ||
                    menu.Selection != (canCast ? -2 : 0))
                    throw new InvalidDataException("Wrong CX spell target or deferred action.");
                menu.Selection = 0;
                Console.WriteLine($"CX pin spell={slot.Param & 65535} self={canCast} receipt={canCast}");
            }
        }
        finally { menu.UnbindSelf(); }
        Console.WriteLine("CX pin rejection=clean withdrawn=clean rebound=fresh");
        return RadialService.CheckTrade(menu, store, players.RootElement.EnumerateArray().Single(record =>
            record.TryGetProperty("trade", out _)).GetProperty("trade"));
    }
}