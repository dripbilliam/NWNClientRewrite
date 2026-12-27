using System.Text.Json;
using CX.Alloy.Db;
using CX.Services.Quickbar;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class QuickbarItemCheck
{
    internal static void Run(JsonElement items, JsonElement tradeArt, JsonElement buttons, Dictionary<int, string> spells,
                             bool reentry, Action present)
    {
        var view = QuickbarService.StandaloneInput ?? throw new InvalidDataException("No quickbar owner.");
        if (view.Active || ItemArtwork.Standalone || RadialIconsPlt.HeldCount != 0) throw new InvalidDataException("Previous item owner still active.");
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
            var catalog = TexRegistry.SessionSource as SessionCatalog ?? throw new InvalidDataException("Missing session files.");
            if (catalog.FrameReads.Count != 0) throw new InvalidDataException("Raster read before the item test.");
            view.Active = true;
            // CX limits first-use frame scans per draw. Leave it enough
            // presentations to read all ten installed item layers.
            for (int i = 0; i < 4; ++i) present();
            var shortcutSheets = items.EnumerateArray().SelectMany(item => item.GetProperty("names").Deserialize<string[]>()!).ToArray();
            catalog.VerifyShortcutFrames(shortcutSheets);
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
            if (expected != 10 || background != 2 || cells != 4 || rotations != 3 || actual != expected)
                throw new InvalidDataException("Missing restored CX item dimensions, rotations or layers.");

            MenuActionCheck.ReadInstalled();
            RadialService.CheckCascade(MenuActionCheck.Source!, present);
            var pair = view.Slots[4];
            var sword = ItemArtwork.FindStandaloneItem(pair.Item)!;
            var shield = ItemArtwork.FindStandaloneItem(pair.Item2)!;
            QuickbarServiceCheck.CheckPairDrag(view, 4, 3, present, () =>
            {
                foreach (var piece in new[] { sword, shield })
                    foreach (var id in piece.Layers)
                        if (Resident(id) == 0 || Quads(3, Resident(id), piece.CanRotate, popup: true) != 1)
                            throw new InvalidDataException("Missing pair at the CX drag pointer.");
            });
            // Preserve another owner's reference when the shortcut lets go.
            using var shared = new PlayerItemIcons(owners);
            shared.Set(pair.Item2, shield.Kind, shield.Width, shield.Height, shield.CanRotate, shield.Names, shield.Rows);
            icons.Remove(pair.Item2);
            present();
            if (!TexRegistry.TryResident(shield.Layers[0], out uint shieldTex, out _) || Quads(4, shieldTex, false) != 1)
                throw new InvalidDataException("Withdrawing one owner lost a shared icon.");
            shared.Dispose();
            present();
            if (ItemArtwork.FindStandaloneItem(pair.Item2) != null || Quads(4, shieldTex, false) != 0)
                throw new InvalidDataException("Withdrawn shield remained on the paired button.");
            int[] rowsA = [0,256,770,771,1028,1029,1286,1287,1536,1536];
            int[] rowsB = [0,256,788,795,1042,1063,1290,1302,1536,1536];
            foreach (var palette in new[] { rowsA, rowsB })
            {
                icons.Set(pair.Item, IconKind.Layered, 2, 2, true, ["ihelm_001"], palette);
                present();
                var helm = ItemArtwork.FindStandaloneItem(pair.Item)!;
                if (!TexRegistry.TryResident(helm.Layers[0], out uint texture, out _) ||
                    Quads(4, texture, true, palette) != 1 || Quads(4, shieldTex, false) != 0)
                    throw new InvalidDataException("Missing dyed helm or stale shield.");
            }
            Armor(icons, owners, pair.Item, present);
            icons.Set(pair.Item, sword.Kind, sword.Width, sword.Height, sword.CanRotate, sword.Names, sword.Rows);
            var restored = ItemArtwork.FindStandaloneItem(pair.Item)!;
            // A reactivated idle texture may be replaced during presentation.
            // Match the live IDs immediately before and after the draw, then
            // require the final texture at every layer on the following frame.
            static uint Resident(TexId id) =>
                TexRegistry.TryResident(id, out uint texture, out _) ? texture : 0;
            uint[] before = restored.Layers.Select(Resident).ToArray();
            present();
            int reminted = 0;
            for (int i = 0; i < restored.Layers.Length; ++i)
            {
                uint current = Resident(restored.Layers[i]);
                int count = current == 0 ? 0 : Quads(4, current, restored.CanRotate);
                if (before[i] != 0 && current != before[i])
                {
                    count += Quads(4, before[i], restored.CanRotate);
                    ++reminted;
                }
                if (count != 1)
                    throw new InvalidDataException($"Restored layer {i}: before={before[i]} current={current} quads={count}.");
            }
            present();
            foreach (var id in restored.Layers)
                if (Resident(id) == 0 || Quads(4, Resident(id), restored.CanRotate) != 1)
                    throw new InvalidDataException("Missing restored weapon after texture replacement.");
            Console.WriteLine($"CX item restore reminted={reminted} first=3 next=3");
            RadialService.CheckTradeOrder(icons, tradeArt, present);
            // A sheet already framed for a shortcut must not be scanned again for its item menu.
            catalog.VerifyShortcutFrames(tradeArt.EnumerateArray().Where(item =>
                    (IconKind)item.GetProperty("kind").GetInt32() is IconKind.Plain or IconKind.Composite)
                .SelectMany(item => item.GetProperty("names").Deserialize<string[]>()!)
                .Except(shortcutSheets, StringComparer.OrdinalIgnoreCase));
            icons.Dispose();
            if (RadialIconsPlt.HeldCount != 0 || ItemArtwork.Standalone)
                throw new InvalidDataException("Armor survived the last item owner.");
            Console.WriteLine("CX quickbar item shared=held withdrawn=gone palette=changed composite=restored");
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

    private static void Armor(PlayerItemIcons icons, HashSet<PlayerItemIcons> owners, uint item, Action present)
    {
        var armor = LiveArea.CheckAppearanceData().GetProperty("armor");
        foreach (var state in new[] { "installed", "tinted", "missing" })
        {
            var input = armor.GetProperty(state);
            var names = input.GetProperty("names").Deserialize<string[]>()!;
            var rows = input.GetProperty("rows").Deserialize<int[]>()!;
            Console.WriteLine($"CX armor {state} inputs={string.Join(',', names)}");
            icons.Set(item, (IconKind)input.GetProperty("kind").GetInt32(), input.GetProperty("width").GetInt32(),
                input.GetProperty("height").GetInt32(), input.GetProperty("rotate").GetInt32() != 0, names, rows);
            using var shared = new PlayerItemIcons(owners);
            var source = ItemArtwork.FindStandaloneItem(item)!;
            if (source.Kind != IconKind.Armor || source.Layers.Length != 0 || !source.Names.SequenceEqual(names))
                throw new InvalidDataException("Lost the received armor source.");
            shared.Set(item, source.Kind, source.Width, source.Height, source.CanRotate, names, rows);
            icons.Remove(item);
            if (state == "tinted" && (rows[16] != 1280 + 42 || rows[26] != 1280 + 33 || rows[36] != 1280 + 17 || rows[46] != 1280 + 29))
                throw new InvalidDataException("Lost the individual torso, belt or shoulder dyes.");
            int pending = 0;
            string fallback = System.Text.Encoding.ASCII.GetString(RadialIcons.DefaultArmorResRef[..^1]);
            for (int i = 0; i < 4; ++i)
            {
                present();
                bool loading = names.Any(n => RadialIconsPlt.HeldState(n) == TexState.Loading);
                if (loading) ++pending;
                if ((state != "missing" || loading) && RadialIconsPlt.HeldState(fallback) != TexState.Free)
                    throw new InvalidDataException("Premature default armor request.");
            }
            string[] expected = state == "missing" ? [fallback] : [names[0], names[1], names[3], names[4]];
            int drawn = 0;
            for (int i = 0; i < expected.Length; i++)
            {
                uint tex = RadialIconsPlt.HeldTexture(expected[i]);
                if (tex != 0 && Quads(4, tex, false, rows[(i * 10)..(i * 10 + 10)]) == 1) ++drawn;
            }
            Console.WriteLine($"CX armor {state} candidates={names.Length} held={RadialIconsPlt.HeldCount} quads={drawn}/{expected.Length} pending={pending}");
            if (names.Any(n => !expected.Contains(n) && RadialIconsPlt.HeldState(n) != TexState.Failed))
                throw new InvalidDataException("A missing armor layer was not resolved by CX.");
            if (drawn != expected.Length) throw new InvalidDataException($"Missing {state} armor layers.");
            shared.Dispose();
            present();
            if (ItemArtwork.FindStandaloneItem(item) != null ||
                expected.Any(name => Quads(4, RadialIconsPlt.HeldTexture(name), false) != 0))
                throw new InvalidDataException("Armor remained after withdrawal.");
        }
    }

    private static int Quads(int slot, uint texture, bool rotated, int[]? palette = null, bool popup = false)
    {
        var layout = QuickbarService.StandaloneButtonLayout(slot, out int held);
        int cell = Enumerable.Range(0, layout.Count).Single(i => layout.ButtonOf(i, held) == slot);
        layout.SlotRect(cell, out float left, out float top, out float right, out float bottom);
        var layer = UiHostService.Windows(popup ? UiLayer.Popup : UiHost.Windows.Single(QuickbarService.IsBar).DrawBand);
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
                if (palette == null ? cmd.Kind != UiDrawKind.Icon :
                    cmd.Kind != UiDrawKind.IconPlt || cmd.Pal == 0 || cmd.Pal != RadialIconsPlt.Palette ||
                    !layer.Rows.AsSpan(cmd.RowsAt, palette.Length).SequenceEqual(palette))
                    throw new InvalidDataException($"Wrong texture or palette rows on button {slot}.");
                bool vertical = layer.Verts[a + 2] == layer.Verts[b + 2] && layer.Verts[a + 3] < layer.Verts[b + 3];
                if (vertical != rotated) throw new InvalidDataException($"Incorrect icon rotation on button {slot}.");
                ++n;
            }
        }
        return n;
    }
}