using System.Text;
using System.Text.Json;
using CX.Services.Quickbar;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade
{
    internal static class QuickbarSpellCheck
    {
        internal static void Run(bool reentry)
        {
            using var catalog = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
            using var players = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
            var cleric = players.RootElement.EnumerateArray().Single(x => x.TryGetProperty("itemButtons", out _));
            var bar = new CustomQuickbar();
            var columns = catalog.RootElement.GetProperty("bar");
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
            bar.SetSpellRows(indices, rows);
            foreach (var item in cleric.GetProperty("items").EnumerateArray())
                bar.SetProperties(item.GetProperty("id").GetUInt32(), item.GetProperty("baseItem").GetInt32(),
                    item.GetProperty("types").Deserialize<int[]>()!, item.GetProperty("subTypes").Deserialize<int[]>()!);
            var buttons = cleric.GetProperty("itemButtons");
            if (buttons.GetArrayLength() != 3 || QuickbarNative.Panel() != IntPtr.Zero)
                throw new InvalidDataException("Unexpected quickbar ownership.");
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
                    QuickbarNative.UnboundIcon(id, second, param, index) != "")
                    throw new InvalidDataException("Original quickbar unexpectedly used the installed data.");
            }
            bar.ReleaseSpellRows();
            Console.WriteLine($"CX quickbar unbound reentry={reentry} server-items=4 spells={rows.Length} buttons=3 icons=0");
        }
    }
}

namespace CX.Services.Quickbar
{
    internal static unsafe partial class QuickbarNative
    {
        internal static string UnboundIcon(uint id, uint second, int param, int index)
            => ItemSpellIcon(id, second, param, index);
    }
}