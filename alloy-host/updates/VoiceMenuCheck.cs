using System.Text.Json;
using CX.Services.Chat;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class VoiceMenuCheck
{
    private static (byte Hotkey, string Text)[][] Installed()
    {
        var path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS") + ".voice";
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
        return doc.RootElement.EnumerateArray().Select(page => page.EnumerateArray().Select(child =>
            (child.GetProperty("Hotkey").GetByte(), child.GetProperty("Text").GetString()!)).ToArray()).ToArray();
    }

    internal static void Run(ChatConnection input, Action present)
    {
        var pages = Installed();
        input.InstallVoice();
        try
        {
            if (pages[0].Length != 5 || pages[1].Length != 9 ||
                !UiHost.Windows.Contains(input.VoiceWindow!))
                throw new InvalidDataException("Missing installed Quick Chat category or window.");
            input.SetVoicePage(1, pages[0]);
            bool opened = VoiceMenu.Panel.Open;
            present();
            present();
            Console.WriteLine($"CX voice original children={input.VoicePage!.Length} client={UiHostService.LiveInternal().Ptr} admitted={opened} drawn={VoiceMenu.Panel.Open} rows={VoiceMenu.Panel.Entries.Length} vertices={input.VoiceVertices}");
        }
        finally { input.ReleaseVoice(); }
    }
}
