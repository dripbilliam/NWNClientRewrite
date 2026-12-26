using System.Text.Json;
using CX.Alloy.Db;
using CX.Services.Quickbar;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class QuickbarItemCheck
{
    internal static void Run(JsonElement items, JsonElement buttons, Dictionary<int, string> spells,
                             bool reentry, Action present)
    {
        var view = QuickbarService.StandaloneInput ?? throw new InvalidDataException("No quickbar owner.");
        if (view.Active || ItemArtwork.Standalone) throw new InvalidDataException("Previous item owner still active.");
        var owners = new HashSet<PlayerItemIcons>();
        using var icons = new PlayerItemIcons(owners);
        using var art = new QuickbarArtwork();
        bool enabled = QuickbarKnobs.Enabled.V, custom = QuickbarKnobs.Replace.V, hidden = QuickbarKnobs.Hidden.V;
        string layout = QuickbarKnobs.Arrange.V;
        int rows = QuickbarKnobs.Rows.V;
        try
        {
            QuickbarKnobs.Enabled.SetTransient(true);
            QuickbarKnobs.Replace.SetTransient(true);
            QuickbarKnobs.Hidden.SetTransient(false);
            QuickbarKnobs.Rows.SetTransient(3);
            QuickbarKnobs.Arrange.SetTransient(reentry ? QuickbarKnobs.Loose : QuickbarKnobs.Stacked);
            foreach (var item in items.EnumerateArray())
                icons.Set(item.GetProperty("id").GetUInt32(), (IconKind)item.GetProperty("kind").GetInt32(),
                    item.GetProperty("width").GetInt32(), item.GetProperty("height").GetInt32(),
                    item.GetProperty("rotate").GetInt32() != 0, item.GetProperty("names").Deserialize<string[]>()!,
                    item.GetProperty("rows").Deserialize<int[]>()!);
            foreach (var button in buttons.EnumerateArray())
            {
                int slot = button.GetProperty("index").GetInt32();
                string bg = spells.GetValueOrDefault(slot, "");
                art.Set(slot, bg);
                view.Slots[slot] = new QuickSlot(QuickbarNative.TypeItem, button.GetProperty("itemId").GetUInt32(),
                    button.GetProperty("secondaryItemId").GetUInt32(), button.GetProperty("intParam").GetInt32(),
                    false, QuickbarNative.OutlineNone, bg, "");
            }
            view.Focused = view.HasCreature = view.AiActive = true;
            view.Active = true;
            present();
            present();
            int cells = 0, rotations = 0, expected = 0, actual = 0, background = 0;
            foreach (var button in buttons.EnumerateArray())
            {
                int slot = button.GetProperty("index").GetInt32();
                var q = QuickbarNative.Read(QuickbarNative.Panel(), slot);
                if (q != view.Slots[slot]) throw new InvalidDataException("Missing restored item shortcut.");
                if (q.Icon.Length != 0) background += Quads(slot, (uint)QuickbarArtwork.Resolve(q.Icon), false);
                foreach (var item in new[] { q.Item, q.Item2 })
                {
                    if (!QuickbarNative.HasItem(item)) continue;
                    var source = ItemArtwork.FindStandaloneItem(item) ?? throw new InvalidDataException("Missing live item.");
                    QuickbarNative.ItemCells(item, out int w, out int h);
                    if ((w, h) == (source.Width, source.Height)) ++cells;
                    if (RadialIcons.CanRotate((nint)item)) ++rotations;
                    foreach (var id in source.Layers)
                    {
                        if (!TexRegistry.TryResident(id, out uint texture, out _) || texture == 0)
                            throw new InvalidDataException($"Missing item texture for {item}.");
                        ++expected;
                        actual += Quads(slot, texture, source.CanRotate);
                    }
                }
            }
            Console.WriteLine($"CX quickbar foreground loose={reentry} cells={cells} rotate={rotations} layers={actual}/{expected} backgrounds={background}");
            if (expected != 10 || background != 2 || cells != 0 || rotations != 0 || actual != 0)
                throw new InvalidDataException("Reassess original CX quickbar item reads.");
        }
        finally
        {
            view.Active = view.Focused = view.HasCreature = view.AiActive = false;
            Array.Clear(view.Slots);
            QuickbarKnobs.Arrange.SetTransient(layout);
            QuickbarKnobs.Rows.SetTransient(rows);
            QuickbarKnobs.Hidden.SetTransient(hidden);
            QuickbarKnobs.Replace.SetTransient(custom);
            QuickbarKnobs.Enabled.SetTransient(enabled);
        }
    }

    private static int Quads(int slot, uint texture, bool rotated)
    {
        var layout = QuickbarService.StandaloneButtonLayout(slot, out int held);
        int cell = Enumerable.Range(0, layout.Count).Single(i => layout.ButtonOf(i, held) == slot);
        layout.SlotRect(cell, out float left, out float top, out float right, out float bottom);
        var layer = UiHostService.Windows(UiHost.Windows.Single(QuickbarService.IsBar).DrawBand);
        int n = 0;
        foreach (var cmd in layer.Cmds.AsSpan(0, layer.CmdN))
        {
            if (cmd.Kind is not (UiDrawKind.Icon or UiDrawKind.IconPlt) || cmd.Tex != texture) continue;
            for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
            {
                int a = v * VertexBatch.Floats, b = a + VertexBatch.Floats, c = b + VertexBatch.Floats;
                float x = (layer.Verts[a] + layer.Verts[c]) / 2 + cmd.OffX;
                float y = (layer.Verts[a + 1] + layer.Verts[c + 1]) / 2 + cmd.OffY;
                if (x <= left || x >= right || y <= top || y >= bottom) continue;
                bool vertical = layer.Verts[a + 2] == layer.Verts[b + 2] && layer.Verts[a + 3] < layer.Verts[b + 3];
                if (vertical != rotated) throw new InvalidDataException($"Incorrect icon rotation on button {slot}.");
                ++n;
            }
        }
        return n;
    }
}