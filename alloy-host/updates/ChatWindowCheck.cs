using System.Text.Json;
using CX.Framework;
using CX.Services.Chat;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class ChatWindowCheck
{
    internal static void Run(ExtenderLog log, HookService hooks, Action present)
    {
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var keys = notes.RootElement.GetProperty("keys").Deserialize<int[]>()!;
        if (!GameGate.InGame || !TextRig.Ready || WindowSnap.HasSource(WindowSnap.Order.Chat) || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Chat check requires the active area without a keyboard grab.");
        var before = UiHost.Windows.ToArray();
        var slash = UiHost.ResolveChord(keys[18]);
        var sink = Notice.Sink;
        bool focused = UiInputService.AppFocused;
        var input = new ChatConnection();
        WindowInputs.SetCodepage(notes.RootElement.GetProperty("single").Deserialize<int[]>()!);
        try
        {
            ChatService.InstallStandalone(log, hooks, input);
            ChatService.BeginStandaloneArea();
            try
            {
                ChatService.InstallStandalone(log, hooks, input);
                throw new InvalidDataException("Duplicate chat admission.");
            }
            catch (InvalidOperationException e) when (e.Message == "Chat registration is occupied.") { }
            var surfaces = UiHost.Windows.Where(ChatService.OwnsStandaloneWindow).ToArray();
            if (surfaces.Length != 2 || !WindowSnap.HasSource(WindowSnap.Order.Chat) ||
                ChatService.MainWindow is not { } main || ChatService.LineCount != 0 || ChatService.WantsKey)
                throw new InvalidDataException("Missing or stale chat surfaces.");
            ChatService.SetStandaloneForeground(false);
            ChatService.Open();
            if (ChatService.WantsKey) throw new InvalidDataException("Background chat took a key.");
            ChatService.SetStandaloneForeground(true);
            // The first draw can publish its own CX skin notice through the live sink.
            present();
            int existing = ChatService.LineCount;
            ChatService.EchoLocal("Chat input");
            int retained = ChatService.LineCount;
            if (retained != existing + 1) throw new InvalidDataException("The local notice did not append exactly once.");
            ChatService.Open();
            fixed (byte* p = "x\0"u8)
                if (!ChatService.WantsKey || !UiHost.AnyKeyboardOwner || !UiHost.DispatchText((nint)p))
                    throw new InvalidDataException($"CX refused the chat input. focus={UiInputService.AppFocused} hud={RustHost.UiHostLiveHudHidden()}");
            present();
            string bands = string.Join(",", surfaces.Select(w => $"{w.DrawBand}={UiHostService.Windows(w.DrawBand).VertN}"));
            Console.WriteLine($"CX chat metrics length={ChatService.Edit.Length} ascii={ChatService.Edit.Text == "x"} footer={main.FooterVisible} lines={ChatService.LineCount} typing={ChatService.IsTyping} owners={surfaces.Count(w => w.WantsKeyboard)} {bands}");
            if (ChatService.Edit.Text != "x" || !main.FooterVisible || ChatService.LineCount != retained ||
                !surfaces.Any(w => w.WantsKeyboard) || !surfaces.Any(w => UiHostService.Windows(w.DrawBand).VertN > 0))
                throw new InvalidDataException("CX did not present the active typing strip.");
            int length = ChatService.Edit.Length;
            bool consumed = UiHost.DispatchWindowKey((uint)keys[3], 0, (uint)keys[2], default);
            Console.WriteLine($"CX chat input backspace={keys[3]} consumed={consumed} before={length} after={ChatService.Edit.Length}");
            if (CX.Engine.EngineFn.SdlSetClipboardText != null || CX.Engine.EngineFn.SdlGetClipboardText != null)
                throw new InvalidDataException("A private editor test must not reach the desktop clipboard.");
            int priorLength = ChatService.Edit.Length;
            fixed (byte* p = "😀\0"u8)
                if (!UiHost.DispatchText((nint)p)) throw new InvalidDataException("CX refused a committed scalar.");
            UiHost.DispatchWindowKey((uint)keys[5], CX.Engine.SdlKeymod.Ctrl, (uint)keys[2], default);
            UiHost.DispatchWindowKey((uint)keys[6], CX.Engine.SdlKeymod.Ctrl, (uint)keys[2], default);
            Console.WriteLine($"CX chat probe scalar={ChatService.Edit.Length - priorLength} selection={ChatService.Edit.HasSelection} copy={input.Events.Count} engineBytes={WindowInputs.EncodeChat("😀").Length}");
            ChatService.SetStandaloneForeground(false);
            UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
            if (ChatService.WantsKey || UiHost.AnyKeyboardOwner || ChatService.Edit.Length != 0)
                throw new InvalidDataException("Lost focus retained keyboard ownership.");
            ChatService.SetStandaloneForeground(true);
            ChatService.Open();
            if (!ChatService.WantsKey) throw new InvalidDataException("CX did not reopen chat.");
            ChatService.ReleaseStandaloneArea();
            if (ChatService.WantsKey || ChatService.StandaloneAreaActive || ChatService.LineCount != retained)
                throw new InvalidDataException("Chat travel did not keep only the backlog.");
            ChatService.BeginStandaloneArea();
            present();
            ChatService.Open();
            if (!ChatService.WantsKey || ChatService.LineCount != retained)
                throw new InvalidDataException("CX lost the active connection on area return.");
        }
        finally
        {
            ChatService.ReleaseStandalone();
            ChatService.ReleaseStandalone();
            WindowInputs.ReleaseLanguage();
        }
        if (!before.SequenceEqual(UiHost.Windows) || slash != UiHost.ResolveChord(keys[18]) || Notice.Sink != sink ||
            UiInputService.AppFocused != focused || UiHost.AnyKeyboardOwner || ChatService.WantsKey ||
            WindowSnap.HasSource(WindowSnap.Order.Chat) || ChatService.LineCount != 0 || ChatService.MainWindow != null)
            throw new InvalidDataException("A chat registration or keyboard survived disconnect.");
        Console.WriteLine("CX chat surfaces=2 text=owned focus=released travel=retained disconnect=clean");
    }
}