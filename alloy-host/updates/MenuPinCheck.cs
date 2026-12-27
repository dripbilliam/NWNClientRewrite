using CX.Services.Radial;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class MenuPinCheck
{
    internal static void Run(MenuActionSource menu,
        delegate* unmanaged<long, uint, byte*, long, int, int, int, int, int, int, int> callback)
    {
        using var players = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(
            Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        uint player = players.RootElement.EnumerateArray().Single(record => record.TryGetProperty("withdrawn", out _))
            .GetProperty("facts").GetProperty("playerOid").GetUInt32();
        menu.BindSelf(player, callback);
        try
        {
            var entries = menu.Slots(0);
            using var tree = new RadialMenuSource(entries);
            var leaves = RadialTree.BuildItems(tree.Menu);
            if (entries.Length != 5 || leaves.Length != entries.Length ||
                leaves.Any(x => string.IsNullOrWhiteSpace(x.Label) || x.Disabled || x.HasChildren))
                throw new InvalidDataException("Missing installed creature commands.");
            foreach (var entry in entries)
            {
                var leaf = RadialTree.ReadSlot(tree.Menu, entry.Index);
                if (entry.Handler != "creature:chat" || leaf.Kind != SlotKind.Entry || leaf.Fn != 0)
                    throw new InvalidDataException("Not a live command.");
                Console.WriteLine($"CX pin control slot={entry.Index} handler={entry.Handler} ready={SelfActions.Ready} token={RadialPins.FnToken(leaf).Length} self={SelfActions.KeyOf(leaf) ?? "none"}");
            }
        }
        finally { menu.UnbindSelf(); }
    }
}