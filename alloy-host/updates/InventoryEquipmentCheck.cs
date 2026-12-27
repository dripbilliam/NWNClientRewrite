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
    }
}