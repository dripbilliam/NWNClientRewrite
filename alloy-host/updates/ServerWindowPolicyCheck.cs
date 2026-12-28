using System.Text.Json;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class ServerWindowPolicyCheck
{
    internal static void Run(nint ctx)
    {
        const string jar = """{"root":{"type":"image","value":"@model:jar","cx":{"model":{"target":"model:plc_x0_jar","size":"64x64"}}}}""";
        const string light = """
            {"root":{"type":"image","value":"@model:jar","cx":{"model":{
              "target":"model:plc_x0_jar","light":"server","lightambient":{"bind":"tint"}}}}}
            """;
        const string ambient = "model.jar.lightambient";
        if (!RustHost.NuiCxArmed || ServerPolicy.HasPrefix("model.jar."))
            throw new InvalidOperationException("Expected an active CX session with no jar policy.");
        var initial = ServerPolicy.Count;
        int serial = 0;
        var replies = new List<JsonElement>();
        ServerNuiWindow Open(string id, string json)
        {
            ++serial;
            return new ServerNuiWindow(ctx, serial, serial, id, json, (body, close) =>
            {
                if (close) throw new InvalidDataException("Unexpected window close request.");
                replies.Add(JsonSerializer.Deserialize<JsonElement>(body));
            });
        }
        static string? Read(string key) => ServerPolicy.TryGet(key, out var value) ? value : null;
        static void Reject(Action action)
        {
            try { action(); }
            catch (InvalidOperationException) { return; }
            throw new InvalidDataException("CX accepted a duplicate or retired window serial.");
        }

        using var first = Open("modelview", jar);
        first.Tick();
        if (first.Headless || Read("model.jar.target") != "model:plc_x0_jar" || Read("model.jar.size") != "64x64")
            throw new InvalidDataException("CX did not hold the server's jar declaration.");
        nint old = checked((nint)first.Serial);
        Reject(() => CxWindows.OpenStandalone(ctx, old, first.Id, jar));
        // A name-only server document never relaxes the CX policy input cap.
        string oversized = JsonSerializer.Serialize(new string('x', 200_001));
        Reject(() => CxWindows.TickStandalone(ctx, old, [("tint", oversized)], _ => { }, (_, _, _, _) => { }));
        using (var next = Open(first.Id, light))
        {
            first.Dispose();
            Reject(() => CxWindows.TickStandalone(ctx, old, [], _ => { }, (_, _, _, _) => { }));
            Reject(() => CxWindows.CloseStandalone(ctx, old));
            if (next.Headless || Read("model.jar.size") != null || Read("model.jar.target") != "model:plc_x0_jar" ||
                Read("model.jar.light") != "server" || Read(ambient) != null)
                throw new InvalidDataException("Closing the old document broke replacement ownership.");
            next.Update("tint", JsonSerializer.SerializeToElement("#ff0000"));
            next.Update("tint", JsonSerializer.SerializeToElement("#00ff00"));
            next.Tick();
            if (!next.HasPolicyBind("tint") || Read(ambient) != "#00ff00" || replies.Count != 0)
                throw new InvalidDataException("CX lost the ordered model lighting updates.");
        }
        if (ServerPolicy.HasPrefix("model.jar.")) throw new InvalidDataException("A visual hold survived close.");

        using (var bad = Open("modelview", """{"root":{"type":"image","value":"@model:jar","cx":{"model":1}}}"""))
        {
            bad.Tick();
            bad.Tick();
            var reply = replies.Single();
            var item = reply.GetProperty("events").EnumerateArray().Single();
            var payload = item.GetProperty("payload");
            if (reply.GetProperty("serial").GetInt64() != bad.Serial || reply.GetProperty("token").GetInt32() != bad.Token ||
                item.GetProperty("type").GetString() != "refused" || item.GetProperty("element").GetString() != "cx" ||
                item.GetProperty("index").GetInt32() != -1 || payload.GetArrayLength() != 4 ||
                payload[1].GetString() != "model.jar" || payload[2].GetString() != "1" ||
                payload[3].GetString() != "model must be an object" || ServerPolicy.HasPrefix("model.jar."))
                throw new InvalidDataException("Malformed model policy did not reach its own window as a single refusal.");
        }

        // Never unwind through native code. A failing callback ends this
        // document and the remaining events aren't delivered to another owner.
        var failure = new InvalidDataException("Reject this window callback.");
        ++serial;
        using (var broken = new ServerNuiWindow(ctx, serial, serial, "modelview",
                   """{"root":{"type":"image","value":"@model:jar","cx":{"model":1}}}""",
                   (_, _) =>
                   {
                       Reject(() => CxWindows.CloseStandalone(ctx, serial));
                       throw failure;
                   }))
        {
            try { broken.Tick(); throw new InvalidDataException("Lost the window callback failure."); }
            catch (InvalidDataException ex) when (ReferenceEquals(ex, failure)) { }
        }
        Console.WriteLine("CX rejected recursive document close and returned the original callback failure.");

        void SessionTint(string? value)
        {
            using var policy = Open("", """{"cx_policy":{"bind":"lighting"}}""");
            policy.Update("lighting", JsonSerializer.SerializeToElement(new Dictionary<string, string?> { [ambient] = value }));
            policy.Tick();
            if (!policy.Headless || !policy.HasPolicyBind("lighting"))
                throw new InvalidDataException("Missing CX session policy binding.");
        }
        try
        {
            SessionTint("#0000ff");
            if (Read(ambient) != "#0000ff") throw new InvalidDataException("Headless hold lost on document close.");
        }
        finally { SessionTint(null); }
        if (ServerPolicy.HasPrefix("model.jar.") || ServerPolicy.Count != initial || replies.Count != 1)
            throw new InvalidDataException("Window policy retained holds or repeated a refusal.");
        Console.WriteLine("CX server window jar=64x64 replacement=clean stale=rejected tint=ordered refusal=1 headless=released");
    }
}
