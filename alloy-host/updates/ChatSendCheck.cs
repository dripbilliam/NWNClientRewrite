using System.Text.Json;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Chat.Core;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class ChatSendCheck
{
    internal static void Edge(ChatConnection input, bool open)
    {
        if (!input.Events.TryDequeue(out var item) || item.Kind != "typing" ||
            item.Code != (open ? TypingSignal.EventFocus : TypingSignal.EventUnfocus) ||
            item.Id is < 0 or > 4 || item.Name.Length != 0 || item.Body.Length != 0)
            throw new InvalidDataException($"Missing chat focus change, expected open={open}.");
    }

    internal static unsafe void Run(ChatConnection input, ChatCompletionCheck.CheckKey check)
    {
        if (ClientApi.Message() != IntPtr.Zero || CX.Engine.EngineFn.NotifyServerGuiEvent != null)
            throw new InvalidOperationException("An offline trial cannot have an original-game sender.");
        var rows = new List<object[]>();
        int sent = input.Sent, focus = input.FocusEvents, submitted = 0;
        void Submit(string typed, int channel, string body = "", long id = -1, string name = "", bool missing = false)
        {
            int mode = TypingSignal.ModeOf(ChatService.MainWindow!.SendChannel);
            check(0, "");
            if (!TypingSignal.Focused) throw new InvalidDataException("Missing CX focus latch.");
            ChatService.Open(); // reopening a live entry must not reissue focus
            check(8, typed, typed);
            check(0, "");
            ++submitted;
            if (TypingSignal.Focused || ChatService.WantsKey || input.Events.Count != (channel == 0 && !missing ? 2 : 3))
                throw new InvalidDataException($"Unexpected chat events for submission {submitted}, count={input.Events.Count}.");
            if (id >= 0) input.SetRoster(1, new() { [(uint)id] = new("Reused", "Other") });
            var events = input.Events.ToArray();
            if (events[0].Id != mode || events[^1].Id != TypingSignal.ModeOf(ChatService.MainWindow!.SendChannel))
                throw new InvalidDataException("A focus event did not carry the CX typing mode.");
            Edge(input, true);
            if (missing)
            {
                if (input.Events.Dequeue() != ("feedback", 106, -1L, "", ""))
                    throw new InvalidDataException("CX did not issue an anonymous missing-recipient message.");
            }
            else if (channel != 0)
            {
                var message = input.Events.Dequeue();
                if (message != ("send", channel, id, name, body))
                    throw new InvalidDataException($"Wrong chat output on submission {submitted}, channel={message.Code} id={message.Id}.");
            }
            Edge(input, false);
            foreach (var row in events) rows.Add([row.Kind, row.Code, row.Id, row.Name, row.Body]);
        }

        void Roster() => input.SetRoster(1, new()
        {
            [1] = new("Local", "Self"),
            [23] = new("Twin", "First"),
            [24] = new("Twin", ChatConnection.ByteText("Second€")),
            [25] = new("First", "Else"),
            [uint.MaxValue] = new("Invalid", "Excluded")
        });
        Roster();
        Submit("Local check", 1, "Local check");
        Submit("/s shout", 2, "shout");
        Submit("/w whisper", 3, "whisper");
        Submit("/p party", 6, "party");
        Submit("/dm group", 14, "group");
        Submit("/s ", 2);
        Submit("/t Twin by-character", 4, "by-character", 23, "First");
        if (TellTarget.TakeEcho("Me: [Tell] by-character") != "First") throw new InvalidDataException("Wrong tell pin.");
        Roster();
        Submit("/tp Second€ echo€", 4, "echo€", 24, "Second€");
        if (TellTarget.TakeEcho(ChatConnection.ByteText("Me: [Tell] echo€")) != ChatConnection.ByteText("Second€"))
            throw new InvalidDataException("The engine-byte tell echo did not match its account.");
        Roster();
        Submit("/tp First by-account", 4, "by-account", 23, "First");
        Roster();
        Submit("/o \"Twin Name\" by-name", 4, "by-name", -1, "Twin Name");
        Submit("/o", 4, "/o");
        Submit("/t Twin", 0);
        Submit("/t Missing text", 0, missing: true);
        Submit("/tp first text", 0, missing: true);
        Submit("/t Invalid text", 0, missing: true);
        if (input.FocusEvents - focus != 2 * submitted || input.Sent - sent != 11 || input.Events.Count != 0)
            throw new InvalidDataException("Unexpected outgoing chat totals.");
        // The Players window supplies an account. Never re-resolve it through
        // the first matching character when both players have the same name.
        void Open(string target, bool account, string expected)
        {
            ChatService.OpenWindowTell(input, target, account);
            Edge(input, true);
            check(5, expected, ctrl: true);
            check(3, "");
            check(2, "");
            Edge(input, false);
        }
        int previous = ChatKnobs.TellOpen.V;
        try
        {
            ChatKnobs.TellOpen.SetTransient((int)TellAutoOpen.Off);
            Open("Second€", true, "/tp \"Second€\" ");
            Open("Twin", false, "/tp \"First\" ");
            Open("Missing", false, "/t \"Missing\" ");
        }
        finally { ChatKnobs.TellOpen.SetTransient(previous); }
        if (input.Events.Count != 0 || input.Sent - sent != 11) throw new InvalidDataException("A prefill sent chat.");
        // This editor is isolated. Only the asserted fixture rows go to the local packet check.
        string path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".sends";
        File.WriteAllBytes(path, JsonSerializer.SerializeToUtf8Bytes(rows));
        input.SetRoster(uint.MaxValue, []);
        Console.WriteLine("CX chat outgoing sends=11 focus=30 channels=6 tells=5 suppressed=4 echo=bytes identity=retained prefill=3 feedback=3");
    }
}