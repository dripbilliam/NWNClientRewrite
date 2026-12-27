using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Observe the normal UiHost walk and the icon submissions it leaves in the
// draw band. Do not lay out, fill or emit either inventory from the check.
internal static class InventoryFrameCheck
{
    internal static void Install(ExtenderLog log, HookService hooks)
    {
        using var doc = Read("NWNANALOG_SPELL_INPUTS");
        var words = doc.RootElement.GetProperty("inventoryWords").Deserialize<Dictionary<uint, string>>()!;
        var events = new InventoryEvents();
        InventoryService.InstallStandalone(log, hooks, new InventoryInput
        {
            Word = id => words[id],
            Status = events.Status, SelectPanel = events.SelectPanel, LootStep = events.LootStep,
            HideContainer = events.CloseContainer, Purchase = events.Purchase, TargetItem = events.TargetItem,
            WorldCommand = events.WorldCommand, Radial = events.Radial, Unequip = events.Unequip
        });
    }

    private static JsonDocument Read(string variable) =>
        JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable(variable)!));

    internal static void Run(bool reentry, Action present)
    {
        using var players = Read("NWNANALOG_SPELL_PLAYERS");
        using var doc = Read("NWNANALOG_SPELL_INPUTS");
        var trade = players.RootElement.EnumerateArray().Single(p => p.TryGetProperty("trade", out _)).GetProperty("trade");
        var data = trade.GetProperty("inventory");
        var secondary = data.GetProperty("associate");
        var keys = doc.RootElement.GetProperty("inventoryKeys").Deserialize<int[]>()!;
        var art = doc.RootElement.GetProperty("bar").GetProperty("inventoryArt").EnumerateArray()
            .ToDictionary(row => row.GetProperty("id").GetUInt32());
        var player = InventoryService.StandaloneInput ?? throw new InvalidDataException("Missing inventory input.");
        var events = new InventoryEvents();
        var other = new InventoryInput { Word = player.Word, Status = events.Status, SelectPanel = events.SelectPanel };
        var previous = UiHost.Windows.ToArray();
        if (ItemArtwork.Standalone) throw new InvalidDataException("Unexpected item catalog.");
        bool enabled = InventoryKnobs.Enabled.V;
        var owners = new HashSet<PlayerItemIcons>();
        using var ownIcons = new PlayerItemIcons(owners);
        using var otherIcons = new PlayerItemIcons(owners);
        try
        {
            InventoryKnobs.Enabled.SetTransient(true);
            other.PlayerId = player.PlayerId = data.GetProperty("player").GetUInt32();
            player.BeginBackpack(player.PlayerId);
            // The player receives an explicit closed container snapshot on admission.
            var empty = new uint[player.ContainerGrid.Length];
            Array.Fill(empty, InventoryModel.Invalid);
            player.ReceiveContainer(InventoryModel.Invalid, -1, false, 0, "", 0, empty, -1);
            InventoryService.AttachStandalone(player, keys);
            var primary = UiHost.Windows.Single(w => !previous.Contains(w) && w.StandsFor == GuiPanel.Inventory);
            uint owner = secondary.GetProperty("ownerId").GetUInt32();
            other.BeginBackpack(owner);
            InventoryService.AttachAssociate(other, keys);
            var surface = UiHost.Windows.Single(w => w.StandsFor == GuiPanel.Inventory && w.PanelTarget?.Invoke() == owner);
            var first = InventoryService.StandaloneWindow;
            var second = InventoryService.AssociateWindow!;
            var ownBag = Populate(player, data, ownIcons);
            var otherBag = Populate(other, secondary, otherIcons);
            InventoryService.SetStandaloneVisible(true, false);
            InventoryService.SetAssociateVisible(true, false);
            foreach (uint id in ownBag) player.BagAdd(id, player.Items[id].RepoY);
            foreach (uint id in otherBag) other.BagAdd(id, other.Items[id].RepoY);
            for (int i = 0; i < 5; ++i) present();
            var catalog = TexRegistry.SessionSource as SessionCatalog ?? throw new InvalidDataException("No catalog.");
            catalog.VerifyInventoryFrames(player.Items.Keys.Select(id => art[id])
                .Where(row => (IconKind)row.GetProperty("kind").GetInt32() is IconKind.Plain or IconKind.Composite)
                .SelectMany(row => row.GetProperty("names").Deserialize<string[]>()!));
            uint[] left = Textures(ownBag), right = Textures(otherBag);
            if (left.Intersect(right).Any()) throw new InvalidDataException("Ambiguous item layers.");
            int p = Quads(primary, left), a = Quads(surface, right);
            bool same = surface.DrawContent == primary.DrawContent && surface.DrawOver == primary.DrawOver;
            Console.WriteLine($"CX inventory frame reentry={reentry} shared={same} player={first.Model.Count}/{first.H}/{p} associate={second.Model.Count}/{second.H}/{a} layers={left.Length}/{right.Length}");
            if (!first.Open || !second.Open || !same || first.Model.Count != ownBag.Count ||
                first.H <= 0 || p != left.Length * 2 || second.Model.Count != 0 || second.H > 0 || a != 0)
                throw new InvalidDataException("Unexpected inventory dispatch.");
            InventoryService.SetAssociateVisible(false, false);
            InventoryService.ReleaseAssociate();
            other.EndBackpack();
            otherIcons.Dispose();
            present();
            if (!first.Open || UiHost.Windows.Contains(surface) || Quads(primary, left) != left.Length ||
                Quads(primary, right) != 0 || otherBag.Any(id => ItemArtwork.FindStandaloneItem(id) != null))
                throw new InvalidDataException("Unexpected inventory after withdrawal.");
        }
        finally
        {
            InventoryService.ResetStandalone();
            other.EndBackpack();
            player.EndBackpack();
            otherIcons.Dispose();
            ownIcons.Dispose();
            InventoryKnobs.Enabled.SetTransient(enabled);
        }
        if (ItemArtwork.Standalone || owners.Count != 0 || !previous.SequenceEqual(UiHost.Windows))
            throw new InvalidDataException("Inventory session survived release.");

        List<uint> Populate(InventoryInput input, JsonElement source, PlayerItemIcons icons)
        {
            var ids = InventoryBackpackCheck.Populate(input, source, out _);
            foreach (uint id in input.Items.Keys.ToArray())
            {
                var icon = art[id];
                input.Items[id] = input.Items[id] with { Name = icon.GetProperty("title").GetString()! };
                icons.Set(id, (IconKind)icon.GetProperty("kind").GetInt32(), icon.GetProperty("width").GetInt32(),
                    icon.GetProperty("height").GetInt32(), icon.GetProperty("rotate").GetInt32() != 0,
                    icon.GetProperty("names").Deserialize<string[]>()!, icon.GetProperty("rows").Deserialize<int[]>()!);
            }
            return ids;
        }
    }

    private static uint[] Textures(List<uint> bag)
    {
        var refs = new List<uint>();
        foreach (uint item in bag)
        {
            var icon = ItemArtwork.FindStandaloneItem(item) ?? throw new InvalidDataException("Missing inventory art.");
            foreach (var id in icon.Layers)
            {
                if (!TexRegistry.TryResident(id, out uint texture, out _) || texture == 0)
                    throw new InvalidDataException("Unresolved inventory artwork.");
                refs.Add(texture);
            }
        }
        if (refs.Count == 0) throw new InvalidDataException("No installed bag textures.");
        return refs.ToArray();
    }

    private static int Quads(Window surface, uint[] textures)
    {
        var layer = UiHostService.Windows(surface.DrawBand);
        int count = 0;
        foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
            if (cmd.Kind is UiDrawKind.Icon or UiDrawKind.IconPlt && textures.Contains(cmd.Tex))
                count += cmd.Count / 6;
        return count;
    }
}