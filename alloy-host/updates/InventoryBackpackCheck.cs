using System.Text.Json;
using CX.Services.Inventory;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class InventoryBackpackCheck
{
    internal static InventoryItem ReadItem(JsonElement row)
    {
        var item = row.GetProperty("item");
        bool inBag = row.GetProperty("channel").GetString() is "R" or "r";
        bool contained = row.GetProperty("channel").GetString() == "C";
        return new InventoryItem(row.GetProperty("owner").GetUInt32(),
            inBag || contained ? row.GetProperty("x").GetInt32() : -1, inBag || contained ? row.GetProperty("y").GetInt32() : -1,
            item.GetProperty("baseItem").GetInt32(), item.GetProperty("stackSize").GetInt32(),
            false, item.GetProperty("canUse").GetInt32() != 0, item.GetProperty("identified").GetInt32() != 0,
            contained, row.GetProperty("width").GetInt32(), row.GetProperty("height").GetInt32(),
            row.GetProperty("mask").GetUInt32(), row.GetProperty("stacking").GetInt32(),
            row.GetProperty("container").GetBoolean(),
            item.GetProperty("properties").EnumerateArray().Select(p => p.GetProperty("type").GetUInt16()).ToArray(), "");
    }

    internal static List<uint> Populate(InventoryInput first, JsonElement data, out int[] equipped)
    {
        equipped = data.GetProperty("boxes").Deserialize<int[]>()!;
        var creature = new uint[InventoryInput.WornColumns];
        data.GetProperty("worn").Deserialize<uint[]>()!.CopyTo(creature, 2);
        fixed (int* pairs = equipped)
        fixed (uint* slots = creature)
            InventoryConnection.ReceiveEquipment(first, pairs, equipped.Length, (int*)slots, creature.Length);
        first.EquipmentChanged();
        first.Gold = data.GetProperty("gold").GetInt32();
        first.WeightTenths = data.GetProperty("weight").GetInt32();
        var ids = new List<uint>();
        foreach (var row in data.GetProperty("items").EnumerateArray())
        {
            var id = row.GetProperty("id").GetUInt32();
            bool inBag = row.GetProperty("channel").GetString() is "R" or "r";
            var facts = ReadItem(row);
            first.Items.Add(id, facts);
            if (inBag)
            {
                ids.Add(id);
                first.BagAdd(id, facts.RepoY);
            }
        }
        return ids;
    }

    internal static void Run(JsonElement data)
    {
        uint player = data.GetProperty("player").GetUInt32();
        var first = new InventoryInput { PlayerId = player };
        var other = new InventoryInput { PlayerId = player };
        try
        {
            first.BeginBackpack(player);
            other.BeginBackpack(player);
            try { first.BeginBackpack(player); throw new InvalidDataException("Accepted duplicate inventory."); }
            catch (InvalidOperationException) { }
            var ids = Populate(first, data, out var equipped);
            var model = new InventoryModel();
            first.Fill(model);
            int worn = model.Equipped.Count(item => item.Oid != InventoryModel.Invalid);
            if (ids.Count != 2 || model.Count != ids.Count || worn != equipped.Length / 2 ||
                model.Gold != first.Gold || model.WeightTenths != first.WeightTenths ||
                first.Sequences != (ids.Count, 1) || !first.BagArrived(0, 0) || first.BagArrived(1, 0))
                throw new InvalidDataException("Installed repository or equipment is incomplete.");
            for (int i = 0; i < equipped.Length; i += 2)
            {
                uint oid = unchecked((uint)equipped[i + 1]);
                int slot = model.SlotOf(oid);
                if (slot < 0 || InventoryModel.Slots[slot].Mask != (uint)equipped[i] ||
                    model.Equipped[slot].BaseId != first.Items[oid].BaseItem || model.Find(oid) >= 0)
                    throw new InvalidDataException("Equipped item missing or admitted to the bag.");
            }
            foreach (var id in ids)
            {
                int index = model.Find(id);
                if (index < 0) throw new InvalidDataException("Missing backpack item.");
                var item = model.Items[index];
                var facts = first.Items[id];
                if (item.X != facts.RepoX || InventoryModel.Flip(item.Y, item.H) != facts.RepoY ||
                    item.W != facts.InvSlotWidth || item.H != facts.InvSlotHeight || item.BaseId != facts.BaseItem ||
                    item.Stack != facts.StackSize || item.SlotMask != facts.EquipSlots || !item.CastSpell ||
                    item.Ghost || item.Unusable || item.Unidentified || item.Container || item.Stackable)
                    throw new InvalidDataException($"Wrong item or active property facts for {id}.");
            }
            InventoryWindowCheck.Run(first);
            int epoch = model.Epoch;
            first.Fill(model);
            if (model.Epoch != epoch || epoch == 0) throw new InvalidDataException("Unstable CX bag epoch.");

            var pickup = ids[0];
            var saved = first.Items[pickup];
            var control = new InventoryModel();
            other.Items.Add(pickup, saved);
            other.Fill(control);
            if (control.Count != 0 || other.Sequences != (0, 0) || control.SlotOf(unchecked((uint)equipped[1])) >= 0)
                throw new InvalidDataException("Shared inventory membership.");
            other.BagAdd(pickup, saved.RepoY);
            other.Fill(control);
            if (control.Count != 1 || control.Find(pickup) < 0) throw new InvalidDataException("Second owner missing.");

            first.BarterAdd(pickup);
            first.Fill(model);
            if (model.Count != 1 || model.Find(pickup) >= 0 || model.Epoch == epoch)
                throw new InvalidDataException("Barter membership retained in repository.");
            int since = first.Sequences.Bag;
            first.BagAdd(pickup, saved.RepoY);
            first.Fill(model);
            if (!first.BagArrived(0, since) || model.Count != 2)
                throw new InvalidDataException("Returned offer missing.");
            first.PruneBagPage(0, since);
            first.Fill(model);
            if (model.Count != 1 || model.Find(pickup) < 0) throw new InvalidDataException("Wrong item pruned.");
            first.Withdraw(pickup);
            first.Items.Add(pickup, saved);
            first.Fill(model);
            if (model.Count != 0) throw new InvalidDataException("Reused ID inherited the old bag admission.");
            foreach (int bad in new[] { -1, InventoryModel.Pages * InventoryModel.Rows })
            {
                try { first.BagAdd(pickup, bad); throw new InvalidOperationException("Malformed row accepted."); }
                catch (InvalidDataException) { }
            }
            if (first.Sequences.Bag != since + 1) throw new InvalidDataException("Invalid receipt advanced CX.");
            first.BagAdd(pickup, saved.RepoY);
            first.Fill(model);
            if (model.Count != 1 || model.Find(pickup) < 0) throw new InvalidDataException("Fresh admission lost.");
            // Remove an equipped identity. Another item can be admitted with
            // that ID before the next equipment publication.
            uint oldSlot = unchecked((uint)equipped[1]);
            first.Withdraw(oldSlot);
            first.Items.Add(oldSlot, saved);
            first.BagAdd(oldSlot, saved.RepoY);
            first.Fill(model);
            if (model.SlotOf(oldSlot) >= 0 || model.Find(oldSlot) < 0)
                throw new InvalidDataException("Replacement inherited a withdrawn equipment slot.");
            first.EndBackpack();
            try { first.Fill(model); throw new InvalidDataException("Released reader accepted."); }
            catch (InvalidOperationException) { }
            first.PlayerId = player;
            first.BeginBackpack(player);
            first.Fill(model);
            other.Fill(control);
            if (model.Count != 0 || first.Sequences != (0, 0) || model.Gold != 0 ||
                model.Equipped.Any(slot => slot.Oid != InventoryModel.Invalid) ||
                control.Count != 1 || control.Find(pickup) < 0 || other.Sequences != (1, 0))
                throw new InvalidDataException("Ownership crossed a release.");
            Console.WriteLine($"CX inventory repository bag={ids.Count} worn={worn} properties=checked barter=returned prune=clean reuse=fresh restart=clean");
        }
        finally
        {
            first.EndBackpack();
            other.EndBackpack();
        }
    }
}