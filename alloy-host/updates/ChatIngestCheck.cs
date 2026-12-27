using System.Text;
using System.Text.Json;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Chat.Core;
using CX.Services.Chat.Render;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class ChatIngestCheck
{
    internal static void RefuseRetired(ChatConnection input)
    {
        int count = ChatService.LineCount;
        try { ChatService.AppendStandalone(input, "retired"u8, 1, 8, 0xfffffffe, default); }
        catch (InvalidOperationException e) when (e.Message == "Retired chat receiver." && ChatService.LineCount == count)
        {
            return;
        }
        throw new InvalidDataException("A retired chat connection appended a line.");
    }

    internal static void Run(ChatConnection input, Action present)
    {
        RefuseRetired(new ChatConnection());
        string path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".lines";
        using var received = JsonDocument.Parse(File.ReadAllBytes(path));
        var packets = received.RootElement;
        if (packets.GetArrayLength() != 2) throw new InvalidDataException("Missing installed speech.");
        const uint npc = 0xfffffffe;
        int start = ChatService.LineCount;
        void Check(byte[] raw, uint mask, int minor, uint player, string portrait, uint filed, string expected)
        {
            int before = ChatService.LineCount;
            byte[] name = Encoding.ASCII.GetBytes(portrait);
            ChatService.AppendStandalone(input, raw, mask, minor, player, name);
            // Release both borrowed buffers before CX draws.
            Array.Clear(name);
            Array.Clear(raw);
            present();
            if (ChatService.LineCount != before + 1) throw new InvalidDataException("Unexpected chat count.");
            var line = WindowRenderer.RingScratch(ChatService.LineCount).Take(ChatService.LineCount)
                .Single(l => l?.RawText == expected);
            if (line.Channel != filed || line.PlayerId != player || line.SenderName != "" ||
                line.PortraitResref != portrait || !line.GameTime.Valid || line.GameTime.Hour != 0 ||
                line.ColorRuns.Length == 0 || RustHost.ChatServerMinor() != InboundChannel.NoMinor)
                throw new InvalidDataException("CX changed the speaker, channel or time of an incoming line.");
        }
        foreach (var packet in packets.EnumerateArray())
        {
            var raw = packet.GetProperty("raw").GetBytesFromBase64();
            uint mask = packet.GetProperty("mask").GetUInt32();
            string portrait = packet.GetProperty("portrait").GetString()!;
            uint player = packet.GetProperty("player").GetUInt32();
            if (player != npc || string.IsNullOrEmpty(portrait)) throw new InvalidDataException("Missing NPC identity.");
            Check(raw, mask, packet.GetProperty("minor").GetInt32(), player, portrait, mask, Encoding.Latin1.GetString(raw));
        }
        // The server minor changes CX's filing even when the engine flag stays the same.
        Check("DM test"u8.ToArray(), 4, 14, npc, "", 0x400, "DM test");
        Check("Tell test"u8.ToArray(), 0x400, 20, npc, "", 0x402, "Tell test");
        Check([0x61, 0, 0xe9], 0x80, -1, npc, "", 0x80, "a\0\u00e9");
        string limit = new('w', ChatService.MaxIngestChars);
        Check(Encoding.ASCII.GetBytes(limit + "overflow"), 0x80, -1, npc, "", 0x80, limit + ChatService.ClipMarker);

        void Reject(int minor, byte[] name)
        {
            try { ChatService.AppendStandalone(input, "invalid"u8, 1, minor, npc, name); }
            catch (InvalidDataException) when (ChatService.LineCount == start + 6) { return; }
            throw new InvalidDataException("Invalid chat fields reached the ring.");
        }
        Reject(256, []);
        Reject(-2, []);
        Reject(8, new byte[17]);
        Reject(8, [65, 0, 66]);
        Reject(8, [0xff]);
        // The second catalog receives the actual local results of the first
        // catalog's editor commands, formatted with its active talk table.
        if (Environment.GetEnvironmentVariable("NWNANALOG_CHAT_FEEDBACK") is { Length: > 0 } feedback)
        {
            using var local = JsonDocument.Parse(File.ReadAllBytes(feedback));
            if (local.RootElement.GetArrayLength() != 2) throw new InvalidDataException("Missing local chat feedback.");
            foreach (var packet in local.RootElement.EnumerateArray())
            {
                byte[] content = packet.GetProperty("raw").GetBytesFromBase64();
                if (packet.GetProperty("mask").GetUInt32() != 0x80 || packet.GetProperty("minor").GetInt32() != -1 ||
                    packet.GetProperty("player").GetUInt32() != npc || packet.GetProperty("portrait").GetString() != "" ||
                    content.Length == 0)
                    throw new InvalidDataException("Local feedback received a speaker or the wrong channel.");
                Check(content, 0x80, -1, npc, "", 0x80, Encoding.Latin1.GetString(content));
            }
            Console.WriteLine("CX feedback ring installed=1 override=1 category=128 borrowed=released");
        }
        Console.WriteLine("CX chat incoming installed=2 dm=2 bytes=1 clipped=1 rejected=5 stale=refused borrowed=released");
    }
}