using System.Text.Json;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;
using NWNAnalog.Upgrade;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    private static void CheckServerEscape(uint escape, bool stock, LiveArea area)
    {
        var panel = stock ? area.ConversationArea() : _window!.EscArea?.Invoke();
        if (!UiHost.TopEscArea(out var top, out _) || top is not { } box || box != panel ||
            box.W <= 0 || box.H <= 0 || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException($"Missing active Escape area stock={stock} panel={panel} top={top}.");
        NuklearContext.CheckLocalInput((ctx, clear) =>
        {
            const string name = "JsonWindow::quest";
            NuiWindowLayout.Attach(ctx);
            try
            {
                Nuklear.nk_input_begin(ctx);
                Nuklear.nk_input_end(ctx);
                var bounds = new Nuklear.Bounds { X = box.X + 1, Y = box.Y + 1, W = 200, H = 100 };
                int shown = Nuklear.nk_begin_titled(ctx, name, "Quest", bounds, Nuklear.Title | Nuklear.Closable);
                try
                {
                    if (shown == 0) throw new InvalidDataException("Missing overlapping quest window.");
                    Nuklear.nk_layout_row_dynamic(ctx, 24, 1);
                    Nuklear.nk_label(ctx, "Quest", Nuklear.TextLeft);
                }
                finally { Nuklear.nk_end(ctx); }

                var under = new UiInputService.EscUnder(false, false, ctx);
                bool Press(UiInputService.EscUnder facts)
                {
                    bool taken = LiveClient.DialogKey(escape, false, false, false, true, false, facts);
                    if (!_open || UiHost.WindowEscape.HasValue || Nuklear.nk_window_find(ctx, name) == 0)
                        throw new InvalidDataException("Escape leaked to a covered dialog or retained an input.");
                    return taken;
                }
                foreach (var blocked in new[] { under with { StockModal = true }, under with { Cutscene = true },
                    under with { NuiEdit = true }, under with { EngineKeyboard = true }, under with { Targeting = true } })
                    if (Press(blocked) || Nuklear.nk_window_is_closed(ctx, name) != 0)
                        throw new InvalidDataException($"Escape ignored a keyboard gate {blocked}.");
                if (!Press(under) || Nuklear.nk_window_is_closed(ctx, name) == 0)
                    throw new InvalidDataException("CX did not close the overlapping server panel.");
            }
            finally { NuiWindowLayout.Detach(ctx); }
            clear(true);
        });
        Console.WriteLine($"CX dialog server stock={stock} gates=5 closed=1 dialog=open binding=released");
    }

    // The normal player and installed artwork are still admitted. Give CX the
    // real conversation and real popup without replacing any window handler.
    internal static void CheckEscapeOrder(ExtenderLog log, HookService hooks, Window inventory,
        Action present, LiveArea area)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_DIALOG_PAGES") is not { Length: > 0 } input) return;
        using var pages = JsonDocument.Parse(File.ReadAllBytes(input));
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var keys = notes.RootElement.GetProperty("keys").Deserialize<uint[]>()!;
        uint escape = keys[2];
        var page = pages.RootElement[0];
        uint owner = page.GetProperty("owner").GetUInt32(), speaker = page.GetProperty("speaker").GetUInt32();
        uint id = page.GetProperty("page").GetUInt32();
        int serial = page.GetProperty("version").GetInt32();
        var ids = page.GetProperty("ids").Deserialize<uint[]>()!;
        var portrait = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(input + ".portraits"))![0];
        var menu = MenuActionCheck.Source ?? throw new InvalidDataException("Missing menu input.");
        int selection = menu.Selection;
        var bag = InventoryService.StandaloneWindow;
        bool enabled = DialogKnobs.Enabled.V, anim = DialogKnobs.Anim.V;
        bool above = DialogKnobs.AboveNui.V, raised = InventoryKnobs.AboveNui.V;
        var chat = new ChatConnection();
        if (!GameGate.InGame || !bag.Open || bag.LootShown || UiHost.AnyKeyboardOwner || UiHost.HasPointerGrab)
            throw new InvalidDataException("Escape check requires the active player inventory.");
        AttachWindow(log, hooks, escape, keys[6], LiveClient.PublishDialogReply, chat.CopyDialogText, area.ConversationArea, observe: false);
        try
        {
            WindowInputs.SetCodepage(notes.RootElement.GetProperty("single").Deserialize<int[]>()!);
            var lines = page.GetProperty("lines").Deserialize<string[]>()!.Select(WindowInputs.EncodeChat).ToArray();
            var text = WindowInputs.EncodeChat(page.GetProperty("body").GetString()!);
            DialogKnobs.Anim.SetTransient(false);
            foreach (bool stock in new[] { false, true })
            foreach (string first in new[] { "menu", "bag", "dialog" })
            {
                bool popup = first == "menu";
                bool top = first == "dialog";
                DialogKnobs.Enabled.SetTransient(!stock);
                InventoryKnobs.AboveNui.SetTransient(!top);
                DialogKnobs.AboveNui.SetTransient(top);
                if (!bag.Open) InventoryService.SetStandaloneVisible(true, false);
                if (EntryStandalone(owner, speaker, text, page.GetProperty("name").GetString()!, portrait) == stock)
                    throw new InvalidDataException("Unexpected dialogue owner.");
                if (stock) area.OpenConversation(StockEntry.Body, StockEntry.Name, StockEntry.Portrait);
                LiveClient.DeliverDialogPage(area, serial, id, lines, ids, 0, 0);
                if (stock) area.CheckStockPage(present, ending: true);
                else present();
                if (popup)
                {
                    RadialService.OpenStandaloneMenu(RootKind.Quickbar, 0, PlayerIdentity.Sep, 64, 64, menu.Slots(0));
                    present();
                    var layer = UiHostService.Windows(UiLayer.Popup);
                    if (RadialService.StandaloneDepth != 1 || layer.VertN == 0 || layer.CmdN == 0)
                        throw new InvalidDataException("Quickbar popup did not draw.");
                }
                if (!bag.Open || !_open || inventory.SuppressChords || inventory.Band != (top ? UiLayer.BelowNui : UiLayer.AboveNui) ||
                    _window!.Band != (stock ? UiLayer.UnderGui : top ? UiLayer.AboveNui : UiLayer.BelowNui))
                    throw new InvalidDataException("Missing inventory and dialogue overlap.");
                void Press()
                {
                    if (!LiveClient.DialogKey(escape, false, false, false, true, false) ||
                        UiHost.WindowEscape.HasValue || menu.Selection != selection || chat.Events.Count != 0)
                        throw new InvalidDataException("Unexpected Escape result.");
                }

                if (popup)
                {
                    Press();
                    if (RadialService.StandaloneOpen || !bag.Open || !_open)
                        throw new InvalidDataException("Escape passed through the menu.");
                }
                // The stock panel is drawn by GuiPass. Raising a dormant overlay
                // must never put that stock panel above the live inventory.
                bool dialogFirst = !stock && top;
                if (!dialogFirst)
                {
                    Press();
                    if (bag.Open || !_open || _dialogId != owner || _pageId != id)
                        throw new InvalidDataException("Escape passed through the inventory.");
                }
                Press();
                if (_open || bag.Open != dialogFirst || UiHost.AnyKeyboardOwner || UiHost.HasPointerGrab)
                    throw new InvalidDataException("Escape did not release the correct window.");
                LiveClient.CheckKeyOutput(area, serial, owner, id, uint.MaxValue, true);
                Console.WriteLine($"CX dialog order stock={stock} top={first} dialogFirst={dialogFirst} abort=1 other=unchanged");
                present();
            }
        }
        finally
        {
            if (RadialService.StandaloneOpen) RadialService.CloseStandalone();
            ReleaseStandalone();
            WindowInputs.ReleaseLanguage();
            InventoryKnobs.AboveNui.SetTransient(raised);
            DialogKnobs.AboveNui.SetTransient(above);
            DialogKnobs.Enabled.SetTransient(enabled);
            DialogKnobs.Anim.SetTransient(anim);
        }
    }
}