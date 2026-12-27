using System.Text;
using System.Text.Json;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Chat.Core;
using CX.Services.Dialog;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class ChatWindowCheck
{
    internal static void Run(ExtenderLog log, HookService hooks, Action present, LiveArea area)
    {
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var keys = notes.RootElement.GetProperty("keys").Deserialize<int[]>()!;
        if (!GameGate.InGame || !TextRig.Ready || WindowSnap.HasSource(WindowSnap.Order.Chat) || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Chat check requires the active area without a keyboard grab.");
        var before = UiHost.Windows.ToArray();
        var slash = UiHost.ResolveChord(keys[18]);
        var sink = Notice.Sink;
        bool focused = UiInputService.AppFocused;
        using var completion = new ChatCompletionCheck();
        var input = completion.Input;
        bool Key(int index, string text = "", bool ctrl = false, bool shift = false)
        {
            fixed (byte* p = Encoding.UTF8.GetBytes(text + "\0"))
                return LiveClient.ChatKeyboard(input, (uint)keys[index], shift, ctrl, false, true, p,
                    new UiInputService.EscUnder(false, false, 0, EngineKeyboard: ChatService.WantsKey));
        }
        void Check(int index, string expected, string text = "", bool ctrl = false, bool shift = false)
        {
            if (!Key(index, text, ctrl, shift) || ChatService.Edit.Text != expected)
                throw new InvalidDataException($"Chat key {index} ctrl={ctrl} shift={shift} observed length={ChatService.Edit.Length}, expected={expected.Length}.");
        }
        void RefuseRetired()
        {
            ChatClockCheck.RefuseRetired(input);
            ChatIngestCheck.RefuseRetired(input);
            try { Key(0); }
            catch (InvalidOperationException e) when (e.Message == "Retired chat keyboard.") { return; }
            throw new InvalidDataException("A retired area retained the keyboard.");
        }
        WindowInputs.SetCodepage(notes.RootElement.GetProperty("single").Deserialize<int[]>()!);
        try
        {
            int[] bad = (int[])keys.Clone();
            bad[2] = bad[0];
            try
            {
                ChatService.InstallStandalone(log, hooks, input, bad);
                throw new InvalidDataException("Chat accepted repeated physical bindings.");
            }
            catch (InvalidDataException e) when (e.Message == "Invalid or repeated window key.") { }
            if (ChatService.StandaloneActive || !before.SequenceEqual(UiHost.Windows))
                throw new InvalidDataException("Chat retained a partial registration.");
            ChatService.InstallStandalone(log, hooks, input, keys);
            RefuseRetired();
            ChatService.BeginStandaloneArea();
            try
            {
                ChatService.InstallStandalone(log, hooks, input, keys);
                throw new InvalidDataException("Duplicate chat admission.");
            }
            catch (InvalidOperationException e) when (e.Message == "Chat registration is occupied.") { }
            var surfaces = UiHost.Windows.Where(ChatService.OwnsStandaloneWindow).ToArray();
            if (surfaces.Length != 2 || !WindowSnap.HasSource(WindowSnap.Order.Chat) ||
                ChatService.MainWindow is not { } main || ChatService.LineCount != 0 || ChatService.WantsKey)
                throw new InvalidDataException("Missing or stale chat surfaces.");
            ChatService.SetStandaloneForeground(false);
            if (Key(0) || ChatService.WantsKey) throw new InvalidDataException("Background chat took a key.");
            ChatService.SetStandaloneForeground(true);
            // The first draw can publish its own CX skin notice through the live sink.
            present();
            ChatClockCheck.Run(input, present);
            ChatIngestCheck.Run(input, present);
            // Exercise CX's ordinary editor with no original-game connection.
            if (ClientApi.Message() != IntPtr.Zero || CX.Engine.EngineFn.NotifyServerGuiEvent != null)
                throw new InvalidOperationException("An offline trial cannot have an original-game sender.");
            Check(0, "");
            if (!TypingSignal.Focused) throw new InvalidDataException("Missing CX focus latch.");
            Check(8, "Local check", "Local check");
            Check(0, "");
            Console.WriteLine($"CX chat original wire focus={input.FocusEvents} sent={input.Sent} pending={input.Events.Count} released={!TypingSignal.Focused}");
            if (input.FocusEvents != 0 || input.Sent != 0 || input.Events.Count != 0 || TypingSignal.Focused || ChatService.WantsKey)
                throw new InvalidDataException("Unexpected sender result without an original game.");
            int existing = ChatService.LineCount;
            ChatService.EchoLocal("Chat input");
            int retained = ChatService.LineCount;
            if (retained != existing + 1) throw new InvalidDataException("The local notice did not append exactly once.");
            if (!Key(0) || !ChatService.WantsKey || !UiHost.AnyKeyboardOwner)
                throw new InvalidDataException("CX declined the physical Enter binding.");
            Check(8, "x", "x");
            present();
            string bands = string.Join(",", surfaces.Select(w => $"{w.DrawBand}={UiHostService.Windows(w.DrawBand).VertN}"));
            Console.WriteLine($"CX chat metrics length={ChatService.Edit.Length} ascii={ChatService.Edit.Text == "x"} footer={main.FooterVisible} lines={ChatService.LineCount} typing={ChatService.IsTyping} owners={surfaces.Count(w => w.WantsKeyboard)} {bands}");
            if (ChatService.Edit.Text != "x" || !main.FooterVisible || ChatService.LineCount != retained ||
                !surfaces.Any(w => w.WantsKeyboard) || !surfaces.Any(w => UiHostService.Windows(w.DrawBand).VertN > 0))
                throw new InvalidDataException("CX did not present the active typing strip.");
            if (CX.Engine.EngineFn.SdlSetClipboardText != null || CX.Engine.EngineFn.SdlGetClipboardText != null)
                throw new InvalidDataException("A private editor test must not reach the desktop clipboard.");
            Check(9, "x?", "😀");
            Check(3, "x");
            Check(3, "");
            Check(8, "x", "x");
            Check(9, "xy", "y");
            Check(16, "xy");
            Check(12, "xy", shift: true);
            Check(6, "xy", ctrl: true);
            if (!input.Events.TryDequeue(out var copied) || copied.Kind != "copy" || copied.Body != "x")
                throw new InvalidDataException("Chat did not copy the selection.");
            Check(5, "xy", ctrl: true);
            Check(8, "", ctrl: true);
            if (!input.Events.TryDequeue(out var cut) || cut.Kind != "copy" || cut.Body != "xy")
                throw new InvalidDataException("Chat did not copy before Cut.");
            input.Paste = "xy😀";
            try { Check(7, "xy?", ctrl: true); }
            finally { input.Paste = ""; }
            Check(13, "xy?");
            Check(4, "xy");
            Check(17, "xy");
            Check(5, "xy", ctrl: true);
            Check(3, "");
            Check(2, "");
            if (ChatService.WantsKey || UiHost.AnyKeyboardOwner)
                throw new InvalidDataException("Physical Escape did not release chat.");
            completion.Verify(Check, RefuseRetired, present);
            Check(18, "/", "/");
            Check(18, "//", "/");
            Check(5, "//", ctrl: true);
            Check(3, "");
            Check(0, "");
            if (ChatService.WantsKey || input.Events.Count != 0)
                throw new InvalidDataException("Empty submit sent text or retained focus.");
            if (Environment.GetEnvironmentVariable("NWNANALOG_DIALOG_PAGES") is { Length: > 0 } path)
            {
                using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
                var page = doc.RootElement[0];
                uint owner = page.GetProperty("owner").GetUInt32(), speaker = page.GetProperty("speaker").GetUInt32();
                uint id = page.GetProperty("page").GetUInt32();
                int serial = page.GetProperty("version").GetInt32();
                var ids = page.GetProperty("ids").Deserialize<uint[]>()!;
                var portrait = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(path + ".portraits"))![0];
                var lines = page.GetProperty("lines").Deserialize<string[]>()!.Select(WindowInputs.EncodeChat).ToArray();
                var body = WindowInputs.EncodeChat(page.GetProperty("body").GetString()!);
                bool enabled = DialogKnobs.Enabled.V, anim = DialogKnobs.Anim.V, above = DialogKnobs.AboveNui.V;
                DialogService.AttachWindow(log, hooks, (uint)keys[2], (uint)keys[6],
                    LiveClient.PublishDialogReply, input.CopyDialogText, area.ConversationArea, observe: false);
                try
                {
                    DialogKnobs.AboveNui.SetTransient(false);
                    DialogKnobs.Anim.SetTransient(false);
                    foreach (bool stock in new[] { false, true })
                    {
                        DialogKnobs.Enabled.SetTransient(!stock);
                        Check(0, "");
                        if (!ChatService.WantsKey || DialogService.EntryStandalone(owner, speaker, body,
                                page.GetProperty("name").GetString()!, portrait) == stock)
                            throw new InvalidDataException("Unexpected overlapping chat owner.");
                        if (stock)
                        {
                            var entry = DialogService.StockEntry;
                            area.OpenConversation(entry.Body, entry.Name, entry.Portrait);
                        }
                        LiveClient.DeliverDialogPage(area, serial, id, lines, ids, 0, 0);
                        if (stock) area.CheckStockPage(present, ending: true);
                        else present();
                        if (!Key(2) || ChatService.WantsKey || !DialogService.StandaloneOpen)
                            throw new InvalidDataException("Escape crossed from the typing line to a conversation.");
                        if (!Key(2) || DialogService.StandaloneOpen || UiHost.WindowEscape != null)
                            throw new InvalidDataException("The next Escape missed the conversation.");
                        LiveClient.CheckKeyOutput(area, serial, owner, id, uint.MaxValue, true);
                        present();
                        Console.WriteLine($"CX chat overlap stock={stock} first=typing second=abort");
                    }
                }
                finally
                {
                    DialogService.ReleaseStandalone();
                    DialogKnobs.Enabled.SetTransient(enabled);
                    DialogKnobs.Anim.SetTransient(anim);
                    DialogKnobs.AboveNui.SetTransient(above);
                }
            }
            Check(1, "");
            Check(8, "x", "x");
            Console.WriteLine("CX chat keys enter=2 scalar=1 erase=2 copy=1 cut=1 paste=1 slash=2 cancel=clean");
            ChatService.SetStandaloneForeground(false);
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
            if (ChatService.WantsKey || UiHost.AnyKeyboardOwner || ChatService.Edit.Length != 0)
                throw new InvalidDataException("Lost focus retained keyboard ownership.");
            ChatService.SetStandaloneForeground(true);
            ChatService.Open();
            if (!ChatService.WantsKey) throw new InvalidDataException("CX did not reopen chat.");
            ChatService.ReleaseStandaloneArea();
            RefuseRetired();
            if (ChatService.WantsKey || ChatService.StandaloneAreaActive || ChatService.LineCount != retained)
                throw new InvalidDataException("Chat travel did not keep only the backlog.");
            ChatService.BeginStandaloneArea();
            present();
            ChatService.Open();
            if (!ChatService.WantsKey || ChatService.LineCount != retained)
                throw new InvalidDataException("CX lost the active connection on area return.");
            ChatClockCheck.Returned(present);
        }
        finally
        {
            ChatService.ReleaseStandalone();
            ChatService.ReleaseStandalone();
            WindowInputs.ReleaseLanguage();
        }
        RefuseRetired();
        if (!before.SequenceEqual(UiHost.Windows) || slash != UiHost.ResolveChord(keys[18]) || Notice.Sink != sink ||
            UiInputService.AppFocused != focused || UiHost.AnyKeyboardOwner || ChatService.WantsKey ||
            WindowSnap.HasSource(WindowSnap.Order.Chat) || ChatService.LineCount != 0 || ChatService.MainWindow != null)
            throw new InvalidDataException("A chat registration or keyboard survived disconnect.");
        Console.WriteLine("CX chat surfaces=2 text=owned focus=released travel=retained disconnect=clean");
    }
}