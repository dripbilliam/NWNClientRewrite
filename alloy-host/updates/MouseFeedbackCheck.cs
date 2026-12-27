using System.Text.Json;
using CX.Framework;
using CX.Services.Camera;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class MouseFeedbackCheck
{
    internal static void Run()
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        if (MouseLookService.WindowFeedbackIds != null || sizeof(MouseLookService.FeedbackMinors) != 6 ||
            sizeof(MouseLookService.WindowFeedback) != 12)
            throw new InvalidDataException("Invalid initial CX feedback protocol.");
        var before = RustHost.MouseLookReport();
        int count = 0, sessions = 0;
        foreach (var player in doc.RootElement.EnumerateArray())
        {
            if (!player.TryGetProperty("mouseFeedback", out var data)) continue;
            byte[] values = data.GetProperty("ids").EnumerateArray().Select(x => x.GetByte()).ToArray();
            fixed (byte* ids = values)
            {
                static void Refused(byte* bytes, int size)
                {
                    try { MouseProtocolInput.Read(bytes, size); }
                    catch (InvalidDataException) { return; }
                    throw new InvalidDataException("Invalid feedback IDs accepted.");
                }
                Refused(ids, values.Length - 1);
                var protocol = MouseProtocolInput.Read(ids, values.Length);
                ids[1] = ids[0];
                Refused(ids, values.Length);
                ids[1] = 0;
                Refused(ids, values.Length);
                MouseLookService.WindowFeedbackIds = protocol;
            }
            try
            {
                ++sessions;
                MouseQueueCheck.Check(player, data, sessions);
                foreach (var packet in data.GetProperty("packets").EnumerateObject())
                {
                    var bytes = packet.Value.GetBytesFromBase64();
                    var label = packet.Name switch
                    {
                        "cancel" or "drive" or "split" or "abort" or "group" => "-",
                        "variant" => "item", "point" => "cast", "selected" => "target",
                        _ => packet.Name
                    };
                    if (bytes.Length < 3 || bytes[0] != 112 || ActionFeedback.Name(bytes[2]) != label ||
                        (bytes[2] == MouseLookService.WindowFeedbackIds.Value.Cancel) != (packet.Name == "cancel"))
                        throw new InvalidDataException($"CX classified {packet.Name} incorrectly.");
                    ++count;
                }
            }
            finally { MouseLookService.WindowFeedbackIds = null; }
        }
        var after = RustHost.MouseLookReport();
        if (sessions != 2 || count != 13 || after.FbSent != before.FbSent || after.FeedbackReady != 0)
            throw new InvalidDataException("Unexpected action feedback activity during protocol checks.");
        Console.WriteLine("CX mouse requests packets=13 cancellation=cleared stale=refused thread=checked retired=clean");
        Console.WriteLine($"CX mouse feedback sessions={sessions} labels={count} malformed=refused unchanged=1");
    }
}