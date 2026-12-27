using System.Text;
using System.Text.Json;
using CX.Services.Quickbar;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class QuickbarSpellCheck
{
    internal static (int[] Indices, QuickbarSpell[] Rows) ReadRows(JsonElement columns)
    {
        int[] indices = columns.GetProperty("indices").Deserialize<int[]>()!;
        string[] icons = columns.GetProperty("icons").Deserialize<string[]>()!;
        int[] offsets = columns.GetProperty("offsets").Deserialize<int[]>()!;
        uint[] children = Array.ConvertAll(columns.GetProperty("children").Deserialize<int[]>()!, x => unchecked((uint)x));
        var rows = new QuickbarSpell[icons.Length];
        if (indices.Length == 0 || rows.Length == 0 || offsets.Length != rows.Length + 1 ||
            offsets[0] != 0 || offsets[^1] != children.Length || children.Length == 0)
            throw new InvalidDataException("Missing installed quickbar rules.");
        for (int i = 0; i < rows.Length; i++)
            rows[i] = new QuickbarSpell(Encoding.UTF8.GetBytes(icons[i]), children[offsets[i]..offsets[i + 1]]);
        return (indices, rows);
    }

    internal static void Run(bool reentry, Action present)
    {
        using var catalog = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
        using var players = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var cleric = players.RootElement.EnumerateArray().Single(x => x.TryGetProperty("itemButtons", out _));
        QuickbarServiceCheck.WithoutPanel();
        var bar = new QuickbarSpellRows();
        var columns = catalog.RootElement.GetProperty("bar");
        var (indices, rows) = ReadRows(columns);
        bar.SetSpellRows(indices, rows);
        foreach (var item in cleric.GetProperty("items").EnumerateArray())
            bar.SetProperties(item.GetProperty("id").GetUInt32(), item.GetProperty("baseItem").GetInt32(),
                item.GetProperty("types").Deserialize<int[]>()!, item.GetProperty("subTypes").Deserialize<int[]>()!);
        var buttons = cleric.GetProperty("itemButtons");
        if (buttons.GetArrayLength() != 3 || QuickbarNative.Panel() != IntPtr.Zero)
            throw new InvalidDataException("Unexpected quickbar ownership.");
        var installed = new Dictionary<int, string>();
        foreach (var button in buttons.EnumerateArray())
        {
            int index = button.GetProperty("index").GetInt32();
            uint id = button.GetProperty("itemId").GetUInt32();
            uint second = button.GetProperty("secondaryItemId").GetUInt32();
            int param = button.GetProperty("intParam").GetInt32();
            var item = bar.Item(id) ?? throw new InvalidDataException("No server item.");
            if (index == 4 ? bar.Item(second) == null : second != 0 || param != 0xff0000 ||
                item.ActiveProperties.Length != 1 || bar.SpellAt(bar.SpellIndex(item.ActiveProperties[0].SubType)) == null)
                throw new InvalidDataException("Missing restored item or its spell.");
            if (QuickbarNative.Read(QuickbarNative.Panel(), index) != default ||
                QuickbarNative.ItemSpellIcon(id, second, param, index) != "")
                throw new InvalidDataException("Original quickbar unexpectedly used the installed data.");
            string expected = index switch { 4 => "", 5 => "is_resurrec", 6 => "is_flmstrike", _ => throw new InvalidDataException() };
            var icon = QuickbarNative.ItemSpellIcon(id, second, param, index, bar);
            if (icon != expected || !ReferenceEquals(icon, QuickbarNative.ItemSpellIcon(id, second, param, index, bar)))
                throw new InvalidDataException($"Restored button {index} received '{icon}', expected '{expected}'.");
            if (index == 4) continue;
            installed.Add(index, icon);
            uint shield = buttons[0].GetProperty("secondaryItemId").GetUInt32();
            if (QuickbarNative.ItemSpellIcon(id, shield, param, index, bar) != "" ||
                QuickbarNative.ItemSpellIcon(id, 0, param | 255, index, bar) != "")
                throw new InvalidDataException("Paired or unassigned item retained a spell background.");
        }
        QuickbarItemCheck.Run(columns.GetProperty("itemArt"), columns.GetProperty("tradeArt"), buttons, installed, reentry, present);
        // Use the actual identified bag item and the same packed word that
        // the native sender checks for the default child of property zero.
        var circle = cleric.GetProperty("trade").GetProperty("inventory").GetProperty("owned").GetProperty("items")[2];
        uint circleId = circle.GetProperty("id").GetUInt32();
        var itemData = circle.GetProperty("item");
        var props = itemData.GetProperty("properties").EnumerateArray().ToArray();
        bar.SetProperties(circleId, itemData.GetProperty("baseItem").GetInt32(),
            props.Select(p => p.GetProperty("type").GetInt32()).ToArray(),
            props.Select(p => p.GetProperty("subtype").GetInt32()).ToArray());
        string Circle(int param) => QuickbarNative.ItemSpellIcon(circleId, 0, param, 0, bar);
        if (Circle(0) != "is_circevil" || Circle(1 << 16) != "is_circgood" || Circle(0xff0000) != "is_protcircl")
            throw new InvalidDataException($"CX did not distinguish the installed circle children and parent. {Circle(0)}/{Circle(1 << 16)}/{Circle(0xff0000)}");
        Console.WriteLine($"CX inventory circle reentry={reentry} child={Circle(0)} next={Circle(1 << 16)} parent={Circle(0xff0000)}");
        int checks = 0;
        foreach (var sample in columns.GetProperty("samples").EnumerateArray())
        {
            // No synthetic IDs for the three installed UTI blueprints.
            var item = new QuickbarItem(sample.GetProperty("base").GetInt32(),
                [new QuickbarProperty(sample.GetProperty("property").GetUInt16(), sample.GetProperty("sub").GetUInt16())]);
            foreach (var query in sample.GetProperty("queries").EnumerateArray())
            {
                string actual = QuickbarNative.TryReadCastSpellProp(default, query[0].GetInt32(), out ushort type, out byte child, item)
                    ? Encoding.UTF8.GetString(QuickbarNative.SpellIconResRef(default, bar.SpellIndex(type), child, bar))
                    : "";
                if (!string.Equals(actual, query[1].GetString(), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Installed quickbar blueprint {item.BaseItem} returned '{actual}' for {query}.");
                ++checks;
            }
        }

        // Exercise a property replacement on the same ID and button, then
        // revoke the table, the item, and finally the entire view.
        uint first = buttons[1].GetProperty("itemId").GetUInt32();
        int packed = buttons[1].GetProperty("intParam").GetInt32();
        string Current() => QuickbarNative.ItemSpellIcon(first, 0, packed, 5, bar);
        var next = bar.Item(buttons[2].GetProperty("itemId").GetUInt32())!;
        var property = next.ActiveProperties.Single();
        QuickbarService.CheckInstalledArt(present, installed[5], installed[6], () =>
        {
            bar.SetProperties(first, next.BaseItem, [property.PropertyName], [property.SubType]);
            return Current();
        });
        if (Current() != "is_flmstrike") throw new InvalidDataException("Old property on reused quickbar ID.");
        bar.SetSpellRows([], []);
        if (Current() != "") throw new InvalidDataException("Retained withdrawn table.");
        bar.SetSpellRows(indices, rows);
        if (Current() != "is_flmstrike") throw new InvalidDataException("Table rebind failed.");
        bar.SetProperties(first, next.BaseItem, [], []);
        if (Current() != "") throw new InvalidDataException("Retained withdrawn property.");
        bar.ReleaseSpellRows();
        if (bar.Item(first) != null || bar.Item(circleId) != null || bar.SpellAt(0) != null || bar.SpellIndex(property.SubType) != -1 || Current() != "")
            throw new InvalidDataException("Retained retired quickbar data.");
        Console.WriteLine($"CX quickbar items reentry={reentry} server=4 pair=empty icons=is_resurrec,is_flmstrike blueprint-checks={checks} rebound=clean released=True");
    }
}