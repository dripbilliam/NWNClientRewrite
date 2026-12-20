using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Quickbar;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private void CheckCustomQuickbar(VkBackend vk, ExtenderLog log)
    {
        if (!UiHostService.StandaloneActive || !TextRig.Ready || !Theme.IsNative)
            throw new InvalidOperationException("Missing CX UI, atlas or native theme.");
        var priorWindows = UiHost.Windows.Count;
        long baseline = Draw();
        try
        {
            OpenCustomBar(_partyOwner, 11, 3, false, 1, 2, false, false, true, false, -1, -1);
            var bar = CustomBar!;
            bool refused = false;
            try { bar.Publish(); }
            catch (InvalidOperationException) { refused = true; }
            if (!refused || bar.Input.Active) throw new InvalidOperationException("Accepted incomplete quickbar.");
            RadialIcons.SetStandaloneItem(42, IconKind.Layered, 2, 2, true, ["ihelm_001"],
                [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            RadialIcons.SetStandaloneItem(43, IconKind.Composite, 1, 4, true,
                ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            for (int i = 0; i < QuickbarNative.Buttons; i++)
            {
                var slot = i switch
                {
                    0 => new QuickSlot(1, 42, 43, 0, false, 0, "", "2"),
                    1 => new QuickSlot(2, 0, 0, 0, false, 0, "ir_buy", "4"),
                    _ => new QuickSlot(0, 0, 0, 0, false, 0, "", "")
                };
                bar.Slot(i, slot, i == 0 ? "Helm" : "");
                QuickbarService.SetStandaloneKey(i, i == 1 ? 'B' : 0, 0, i == 1 ? "B" : "");
                bar.Keys[i] = true;
            }
            bar.Input.HasCreature = bar.Input.AiActive = bar.Input.Focused = true;
            bar.StateReady = true;
            Draw();
            long shown = Draw();
            var layout = QuickbarService.StandaloneLayout;
            var stats = System.Text.Json.JsonSerializer.Serialize(bar.Stats());
            log.Info($"CX window admission {baseline}/{shown} {stats}");
            var kinds = UiHost.Layers.Select(UiHostService.Windows)
                .SelectMany(layer => layer.Cmds.Take(layer.CmdN)).Select(cmd => cmd.Kind).ToHashSet();
            if (shown <= baseline || !QuickbarService.CxShowing || !QuickbarService.StandaloneSkinArmed ||
                !kinds.IsSupersetOf(new[] { UiDrawKind.Text, UiDrawKind.Skin, UiDrawKind.Icon, UiDrawKind.IconPlt }))
                throw new InvalidDataException("Missing native quickbar window submissions: " + stats);
            for (int i = 0; i < 36; ++i)
            {
                var r = bar.Bounds(i);
                int x = (int)(r.X + r.Z * .5f), y = (int)(r.Y + r.W * .5f);
                if (r.Z <= 0 || r.W <= 0 || QuickbarService.SlotAt(x, y) != i)
                    throw new InvalidOperationException($"CX quickbar cell {i} could not be picked at {r}.");
            }
            // Drive the normal frame-polled slot drag and popup pass. Consume
            // the callback here without sending a gameplay request.
            var from = bar.Bounds(1);
            var to = bar.Bounds(2);
            bar.Input.MouseX = (int)(from.X + from.Z / 2);
            bar.Input.MouseY = (int)(from.Y + from.W / 2);
            bar.Input.Left = true;
            Draw();
            bar.Input.MouseX = (int)(to.X + to.Z / 2);
            bar.Input.MouseY = (int)(to.Y + to.W / 2);
            Draw();
            var popup = UiHostService.Windows(UiLayer.Popup);
            if (!QuickbarService.SlotDragging || !popup.Cmds.Take(popup.CmdN).Any(c => c.Kind == UiDrawKind.Icon))
                throw new InvalidOperationException("Missing CX dragged shortcut icon.");
            bar.Input.Left = false;
            Draw();
            if (QuickbarService.SlotDragging || !bar.Events.TryDequeue(out var swap) ||
                swap.Name != "swap" || swap.Values![0] != 1 || swap.Values[1] != 2 || bar.Events.Count != 0)
                throw new InvalidOperationException("Missing or duplicate CX swap callback.");
            if (!QuickbarService.StandaloneKey('B', "B", false, false, false, false) ||
                !bar.Events.TryDequeue(out var press) || press.Name != "press" || press.Values![0] != 1)
                throw new InvalidOperationException("Missing CX shortcut callback.");
            bar.Input.Typing = true;
            if (QuickbarService.StandaloneKey('B', "B", false, false, false, false) || bar.Events.Count != 0)
                throw new InvalidOperationException("Quickbar consumed typing.");
            bar.Input.Typing = false;
            bar.Input.AiActive = false;
            QuickbarService.StandaloneKey('B', "B", false, false, false, false);
            if (bar.Events.Count != 0) throw new InvalidOperationException("Quickbar ignored command eligibility.");
            bar.Input.AiActive = true;
            bar.Configure(2, true, .75f, 4, true, false, true, false, -1, -1);
            bar.Input.Modifiers = QuickbarService.StandaloneModifiers(false, true, false);
            Draw();
            if (layout.Count != 24 || !layout.SideBySide || QuickbarService.StandaloneHeld != 2 ||
                bar.Bounds(24).Z <= 0 || bar.Bounds(0).Z > 0)
                throw new InvalidOperationException("Missing CX quickbar bank selection.");
            QuickbarService.StartBinding();
            Draw();
            if (!QuickbarService.StandaloneBinding || layout.Count != 36)
                throw new InvalidOperationException("CX binding focus did not expose all banks.");
            var pick = bar.Bounds(1);
            bar.Input.MouseX = (int)(pick.X + pick.Z / 2);
            bar.Input.MouseY = (int)(pick.Y + pick.W / 2);
            if (!QuickbarService.StandaloneKey('J', "J", false, false, false, false) ||
                !bar.Events.TryDequeue(out var bind) || bind.Name != "bind" || bind.Values![0] != 1 || bind.Values[1] != 'J')
                throw new InvalidOperationException("CX did not deliver the selected key.");
            QuickbarService.StopBinding();
            bar.Input.Modifiers = 0;
            bar.Configure(1, false, 1, 2, false, false, true, false, -1, -1);
            Draw();
            int gripX = (int)(layout.X + 2), gripY = (int)(layout.Y + layout.H / 2);
            if (!UiHost.DispatchMouseButton(true, 1, gripX, gripY) || !QuickbarService.StandaloneMoving ||
                !UiHost.DispatchMouseMotion(gripX + 20, gripY - 60) ||
                !UiHost.DispatchMouseButton(false, 1, gripX + 20, gripY - 60) ||
                !bar.Events.TryDequeue(out var move) || move.Name != "move" ||
                move.Position != new Vector2(layout.X, layout.Y))
                throw new InvalidOperationException("Missing CX grouped movement.");
            gripX = (int)(layout.X + 2);
            gripY = (int)(layout.Y + layout.H / 2);
            if (!UiHost.DispatchMouseButton(true, 1, gripX, gripY) || !QuickbarService.StandaloneMoving)
                throw new InvalidOperationException("Missing grip before lost focus.");
            bar.Focus(false);
            if (QuickbarService.StandaloneMoving || bar.Events.Count != 0 || bar.Input.Active)
                throw new InvalidOperationException("CX kept a drag or committed movement after focus loss.");
            Draw();
            bar.Focus(true);
            Draw();
            if (!QuickbarService.CxShowing || QuickbarService.StandaloneMoving || bar.Bounds(1).Z <= 0)
                throw new InvalidOperationException("CX did not resume after focus loss.");
            CloseCustomBar();
            long restored = Draw();
            if (restored != baseline || UiHost.Windows.Count != priorWindows || QuickbarService.CxActive ||
                QuickbarService.StandaloneMoving || QuickbarService.StandaloneBinding || RadialIcons.Standalone)
                throw new InvalidOperationException($"CX bar retained window or icon resources {baseline}/{shown}/{restored}.");
            log.Info($"CX window verified: {baseline}/{shown}/{restored} GUI draws, 36 picks, Shift/Ctrl layout, key, focus, binding, slot drag, swap, grouped movement and lost focus.");
        }
        finally { CloseCustomBar(); }

        long Draw()
        {
            var before = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            CustomBar?.Presented();
            var after = GuiTotals();
            if (after.Submits != before.Submits + 1 || vk.HostFrameHeld || vk.Faults != 0 || vk.Presents != 0)
                throw new InvalidOperationException("CX window submission failed.");
            return after.Draws - before.Draws;
        }
    }
}
