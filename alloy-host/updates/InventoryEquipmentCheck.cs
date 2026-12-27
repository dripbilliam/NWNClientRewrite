using System.Text.Json;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class InventoryEquipmentCheck
{
    internal static void Original(ExtenderLog log, HookService hooks)
    {
        var windows = UiHost.Windows.ToArray();
        // Inventory startup runs ServerPolicy.SelfCheck, including card and style refusals.
        CX.Services.Cards.CardRegistry.Init(log);
        new InventoryService().Initialize(log, hooks);
        var model = new InventoryModel();
        InventoryNative.Fill(model);
        if (!windows.SequenceEqual(UiHost.Windows) || FrameRegistry.Global.Names(FramePhase.Start).Contains("Inventory.models") ||
            InventoryNative.PlayerId() != InventoryModel.Invalid || model.Count != 0 ||
            model.Equipped.Any(slot => slot.Oid != InventoryModel.Invalid))
            throw new InvalidDataException("Unexpected original inventory owner.");
        Console.WriteLine("CX inventory original windows=0 player=missing equipment=empty");
    }

    internal static void OriginalBag(JsonElement data)
    {
        int seq = InventoryNative.BagSeq;
        int count = 0;
        foreach (var row in data.GetProperty("items").EnumerateArray())
        {
            if (row.GetProperty("channel").GetString() != "R") continue;
            InventoryNative.TrackBagAdd(row.GetProperty("id").GetUInt32());
            ++count;
        }
        var original = new InventoryModel();
        InventoryNative.Fill(original);
        if (count == 0 || InventoryNative.BagSeq != seq || original.Count != 0)
            throw new InvalidDataException("Inventory receipt control changed.");
        Console.WriteLine($"CX inventory original bag={count} admitted=0 seq=unchanged");
    }

    internal static void CheckHead(JsonElement record, MenuTradeInput input)
    {
        uint oid = record.GetProperty("id").GetUInt32();
        var pairs = record.GetProperty("boxes").Deserialize<int[]>()!;
        var boxes = new uint[InventoryModel.Slots.Length];
        fixed (int* p = pairs) InventoryConnection.SetEquipment(boxes, p, pairs.Length, false);
        int head = Array.FindIndex(InventoryModel.Slots, slot => slot.Mask == 1);
        var resolved = new uint[boxes.Length];
        InventoryNative.WornIds(boxes, input.Worn, resolved);
        bool admitted = record.GetProperty("channel").GetString() == "I";
        if ((boxes[head] == oid) != admitted || input.Worn[0] != oid || input.HeadKnown != 1 ||
            input.HeadSlot != (admitted ? 1u : uint.MaxValue) || resolved[head] != oid)
            throw new InvalidDataException("Unexpected original CX worn source.");
        Console.WriteLine($"CX inventory head box={admitted} itemSlot={input.HeadSlot} creature=True raw=True");

        var owner = new InventoryInput();
        var other = new InventoryInput();
        var raw = input.Creature;
        var before = raw.ToArray();
        fixed (int* p = pairs)
        fixed (uint* row = raw)
        {
            InventoryConnection.ReceiveEquipment(owner, p, pairs.Length, (int*)row, raw.Length);
            InventoryNative.WornIds(owner.Equipped, owner.Worn, resolved);
            if (resolved[head] != (admitted ? oid : InventoryModel.Invalid) ||
                !raw.SequenceEqual(before) || !owner.Equipped.SequenceEqual(boxes) ||
                !owner.Worn.AsSpan(1).SequenceEqual(input.Worn[1..]))
                throw new InvalidDataException("Incorrect CX inventory slot ownership.");
            try
            {
                InventoryConnection.ReceiveEquipment(owner, null, 0, (int*)row, raw.Length - 1);
                throw new InvalidOperationException("Accepted short equipment.");
            }
            catch (InvalidDataException) { }
            var invalid = before.ToArray();
            invalid[0] = 2;
            try
            {
                fixed (uint* bad = invalid)
                    InventoryConnection.ReceiveEquipment(owner, null, 0, (int*)bad, invalid.Length);
                throw new InvalidOperationException("Accepted malformed item disclosure.");
            }
            catch (InvalidDataException) { }
            if (owner.Worn[0] != resolved[head] || !owner.Equipped.SequenceEqual(boxes))
                throw new InvalidDataException("Malformed input changed an active inventory.");
            // An undisclosed helmet slot is different from an acknowledged removal.
            var unknown = before.ToArray();
            unknown[0] = 0;
            fixed (uint* absent = unknown)
                InventoryConnection.ReceiveEquipment(other, null, 0, (int*)absent, unknown.Length);
        }
        if (other.Worn[0] != oid || other.Equipped.Any(x => x != InventoryModel.Invalid))
            throw new InvalidDataException("Undisclosed helmet was treated as removed.");
        owner.ResetEquipment();
        if (owner.Worn.Concat(owner.Equipped).Any(x => x != InventoryModel.Invalid) || other.Worn[0] != oid)
            throw new InvalidDataException("Inventory equipment crossed owners.");
        other.ResetEquipment();
        Console.WriteLine($"CX inventory receipt box={admitted} resolved={resolved[head] == oid} unknown=kept rejected=clean release=clean");
    }
}