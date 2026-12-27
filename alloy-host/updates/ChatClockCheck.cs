using System.Text.Json;
using CX.Services.Chat;
using CX.Services.Chat.Core;
using CX.Services.Chat.Render;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class ChatClockCheck
{
    private static ChatLine Sample(string marker, Action present)
    {
        ChatService.EchoLocal(marker);
        present();
        var lines = WindowRenderer.RingScratch(ChatService.LineCount);
        return lines.Single(l => l?.RawText == marker);
    }

    internal static void Run(ChatConnection input, Action present)
    {
        string path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".clock";
        var samples = JsonSerializer.Deserialize<int[][]>(File.ReadAllBytes(path))!;
        foreach (var row in samples)
        {
            input.ModuleClock = (row[0], row[1]);
            present();
            var line = Sample($"Module clock {row[0]}", present);
            Console.WriteLine($"CX chat clock module={row[0]} rate={row[1]} valid={line.GameTime.Valid}");
        }
    }
}