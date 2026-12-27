using System.Text.Json;
using CX.Framework;
using CX.Services.Chat;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class ChatWindowCheck
{
    internal static void Run(ExtenderLog log, HookService hooks)
    {
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var keys = notes.RootElement.GetProperty("keys").Deserialize<int[]>()!;
        if (!GameGate.InGame || !TextRig.Ready || WindowSnap.HasSource(WindowSnap.Order.Chat) || UiHost.AnyKeyboardOwner)
            throw new InvalidDataException("Chat check requires the active area without a keyboard grab.");
        int before = UiHost.Windows.Count;
        new ChatService().Initialize(log, hooks);
        try
        {
            ChatService.Open();
            bool key = UiHost.DispatchKey((uint)keys[0], 0);
            Console.WriteLine($"CX chat startup enabled={ChatService.Enabled} snap={WindowSnap.HasSource(WindowSnap.Order.Chat)} surfaces={UiHost.Windows.Count - before} layout={ChatService.MainWindow != null} open={ChatService.WantsKey} return={keys[0]} consumed={key} escape={keys[2]}");
        }
        finally
        {
            WindowSnap.UnregisterPlacing(ChatService.AnyWindowPlacing);
            WindowSnap.Unregister(WindowSnap.Order.Chat);
        }
    }
}