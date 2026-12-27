using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Quickbar;
using NWNAnalog.Upgrade;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Use the same installed buttons the inventory just dropped onto.
    internal static void CheckStockItems(SeamRegistry registry, DbId scene, DbId camera, DbId[] buttons,
        JsonElement actor, JsonElement columns, bool reentry, Action present)
    {
        DbId Create(string model, DbId target, DbId button, string? hook)
        {
            int part = DbAnim.PartByName(button, hook!);
            if (target != scene || part < 0) throw new InvalidDataException("Missing stock attachment.");
            var obj = QuickbarObject(registry, model);
            ObjectSlots.AttachAt(obj, Facade.ObjectShell(obj), button, part, ObjectSlots.Mode(0));
            DbAnim.ComposeFor(obj);
            return obj;
        }

        var art = columns.GetProperty("stockArt").EnumerateArray().ToDictionary(row => row.GetProperty("id").GetUInt32());
        var (indices, rows) = QuickbarSpellCheck.ReadRows(columns);
        var icons = new StockQuickbarIcons(Create);
        var assigned = actor.GetProperty("itemButtons");
        var circle = actor.GetProperty("trade").GetProperty("inventory").GetProperty("owned").GetProperty("items")[2];
        uint id = circle.GetProperty("id").GetUInt32();
        var history = new List<DbId>();
        int first = QuickbarLayout.Button(reentry ? 2 : 0, 0);
        string[] Names(uint oid) => art[oid].GetProperty("names").Deserialize<string[]>()!;

        void Set(int slot, uint oid, uint second, int param)
        {
            var item = art[oid];
            icons.SetItem(scene, buttons[slot], 1, first + slot, oid, second, param, item.GetProperty("base").GetInt32(),
                item.GetProperty("types").Deserialize<int[]>()!, item.GetProperty("subtypes").Deserialize<int[]>()!,
                item.GetProperty("model").GetString()!, Names(oid), item.GetProperty("rows").Deserialize<int[]>()!);
            if (icons.Spells.ItemCount != 0) throw new InvalidDataException("Retained a borrowed item.");
            if (second == 0) return;
            var offhand = art[second];
            icons.Set(scene, buttons[slot], 1, first + slot, true, offhand.GetProperty("model").GetString()!,
                Names(second), offhand.GetProperty("rows").Deserialize<int[]>()!);
        }

        void Draw()
        {
            RequestGuiView(scene, camera);
            present();
            if (DbGui.LastIssued <= 0) throw new InvalidDataException("Missing stock bar draw. " + DbGui.Stats());
        }

        void Check(int slot, int layer, params string[] expected)
        {
            var icon = icons.Handles[2 * (first + slot) + layer];
            if (expected.Length == 0 && icon.IsNull) return;
            if (!SceneDb.Objects.Valid(icon) || SceneDb.ObjScene[icon.Index] != scene ||
                SceneDb.ObjAttachTo[icon.Index] != buttons[slot])
                throw new InvalidDataException($"Stock slot {slot} lost layer {layer}.");
            history.Add(icon);
            int start = SceneDb.ObjPartFirst[icon.Index];
            var actual = new List<string>();
            for (int p = start; p < start + SceneDb.ObjPartCount[icon.Index]; ++p)
            {
                if (SceneDb.PartTexId[p * 4] == 0) continue;
                var texture = SceneDb.PartTex(p, 0);
                if (!TexRegistry.Resident(texture)) throw new InvalidDataException($"Nonresident stock texture at {slot}.");
                actual.Add(TexRegistry.ResrefOf(texture));
            }
            if (expected.Length == 0 || expected.Any(name => !actual.Contains(name, StringComparer.OrdinalIgnoreCase)))
                throw new InvalidDataException($"Stock {slot}/{layer}: {string.Join(',', actual)} expected {string.Join(',', expected)}.");
        }

        try
        {
            icons.Spells.SetSpellRows(indices, rows);
            foreach (var button in assigned.EnumerateArray())
                Set(button.GetProperty("index").GetInt32(), button.GetProperty("itemId").GetUInt32(),
                    button.GetProperty("secondaryItemId").GetUInt32(), button.GetProperty("intParam").GetInt32());
            Draw();
            Check(4, 0, Names(assigned[0].GetProperty("itemId").GetUInt32()));
            Check(4, 1, Names(assigned[0].GetProperty("secondaryItemId").GetUInt32()));
            Check(5, 0, "is_resurrec");
            Check(5, 1, Names(assigned[1].GetProperty("itemId").GetUInt32()));
            Check(6, 0, "is_flmstrike");
            Check(6, 1, Names(assigned[2].GetProperty("itemId").GetUInt32()));
            foreach (var (param, name) in new[] { (0, "is_circevil"), (1 << 16, "is_circgood"), (0xff0000, "is_protcircl") })
            {
                Set(5, id, 0, param);
                Draw();
                Check(5, 0, name);
                Check(5, 1, Names(id));
            }
            Set(5, id, 0, 0xff00ff);
            Draw();
            Check(5, 0, Names(id));
            Check(5, 1);
        }
        finally { icons.Clear(); }
        if (icons.Spells.SpellCount != 0 || icons.Spells.ItemCount != 0 ||
            icons.Handles.Any(h => !h.IsNull) || history.Any(h => SceneDb.Objects.Valid(h)))
            throw new InvalidDataException("Retired bar retained a stock icon or spell.");
        Console.WriteLine($"CX stock items reentry={reentry} pair=2 spells=2 children=2 parent=1 cleared=True");
    }
}