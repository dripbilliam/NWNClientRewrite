using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Services.Chat;
using CX.Ui;
using CX.Services.Chat.Core;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class ChatRosterCheck
{
    private static void Deliver(ChatConnection input, JsonElement packet, bool duplicate = false)
    {
        var ids = packet.GetProperty("players").Deserialize<int[]>()!;
        var actors = packet.GetProperty("creatures").Deserialize<int[]>()!;
        var party = packet.GetProperty("party").Deserialize<int[]>()!;
        var characters = packet.GetProperty("characters").Deserialize<string[]>()!;
        var accounts = packet.GetProperty("accounts").Deserialize<string[]>()!;
        if (new[] { actors.Length, party.Length, characters.Length, accounts.Length }.Any(n => n != ids.Length))
            throw new InvalidDataException("Mismatched roster columns.");
        if (duplicate) ids[1] = ids[0];
        nint[] names = new nint[ids.Length], players = new nint[ids.Length];
        try
        {
            for (int i = 0; i < ids.Length; ++i)
            {
                names[i] = Marshal.StringToCoTaskMemUTF8(characters[i]);
                players[i] = Marshal.StringToCoTaskMemUTF8(accounts[i]);
            }
            fixed (int* id = ids, creature = actors, owner = party)
            fixed (nint* name = names, account = players)
                input.ReadRoster(packet.GetProperty("local").GetUInt32(), (uint*)id, (byte**)name,
                    (byte**)account, (uint*)creature, (uint*)owner, ids.Length);
        }
        finally
        {
            foreach (var name in names) Marshal.FreeCoTaskMem(name);
            foreach (var account in players) Marshal.FreeCoTaskMem(account);
        }
    }

    internal static unsafe void Run(ChatConnection input, ChatCompletionCheck.CheckKey check, Action present)
    {
        string path = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".roster";
        using var doc = JsonDocument.Parse(File.ReadAllBytes(path));
        var rows = doc.RootElement;
        if (rows.GetArrayLength() != 8) throw new InvalidDataException("Missing control changes.");
        IPlayerResolver resolver = input;
        const string same = "Selected Character";
        const uint local = 0x80000003, peer = 0x80000013, other = 0x80000014;
        void Expect(uint own, uint remote)
        {
            if (resolver.LocalIngestId() != 0 || resolver.PlayerOfCreature(own) != 0 ||
                resolver.CreatureOf(0) != own || resolver.PlayerOfCreature(remote) != 7 ||
                resolver.CreatureOf(7) != remote || resolver.ResolvePlayer("Peer") != 7 ||
                resolver.PartyObjectOf(same) != 0x80000002 || resolver.PartyObjectOf("Peer") != null ||
                TellTarget.OfPlate(same, remote, resolver) != 7 || resolver.Resolve(same) != 0)
                throw new InvalidDataException("Player, controlled creature and selected character were confused.");
        }
        Deliver(input, rows[0]);
        Expect(local, peer);
        try
        {
            Deliver(input, rows[1], duplicate: true);
            throw new InvalidDataException("Duplicate player accepted.");
        }
        catch (InvalidDataException e) when (e.Message == "Duplicate chat player.") { }
        Expect(local, peer);
        using var speech = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".speaker"));
        var row = speech.RootElement;
        var raw = row.GetProperty("raw").GetBytesFromBase64();
        string image = row.GetProperty("portrait").GetString()!;
        var portraitBytes = System.Text.Encoding.ASCII.GetBytes(image);
        string account = row.GetProperty("account").GetString()!;
        uint player = row.GetProperty("player").GetUInt32(), mask = row.GetProperty("mask").GetUInt32();
        int minor = row.GetProperty("minor").GetInt32();
        Deliver(input, rows[6]);
        if (player != 7 || account != "Peer" || resolver.PlayerNameOf(7) != "Replacement" ||
            resolver.ResolvePlayer("Peer") != 57 || resolver.CreatureOf(57) != 0x80000044)
            throw new InvalidDataException("Expected a reused player ID and a returning speaker.");
        bool rejected = false;
        try { input.ReceiveSpeech(raw, mask, 256, player, portraitBytes, account); }
        catch (InvalidDataException) { rejected = true; }
        if (!rejected || resolver.PlayerNameOf(7) != "Replacement")
            throw new InvalidDataException("Failed chat ingestion retained the speaker.");
        input.ReceiveSpeech(raw, mask, minor, player, portraitBytes, account);
        Array.Clear(raw);
        Array.Clear(portraitBytes);
        present();
        present();
        ChatService.SettlePortrait(present);
        var win = ChatService.MainWindow!;
        var hit = win.PortraitHits.Single(h => h.PlayerId == 7 && h.Speaker == "Peer" && !h.TipOnly);
        ChatService.CheckPortraitDraw(hit, image);
        if (resolver.PlayerNameOf(7) != "Replacement" || TellTarget.OfLine(hit.Speaker, hit.PlayerId, resolver).PlayerId != 57)
            throw new InvalidDataException("A delayed portrait now belongs to a replacement player.");
        Console.WriteLine("CX delayed speaker old=7 live=57 replacement=isolated rejected=clean");
        Deliver(input, rows[1]);
        Expect(local, other);
        var clicks = new List<object[]>();
        void ClickPeer(bool online)
        {
            var portrait = win.PortraitHits.Single(h => h.PlayerId == 7 && h.Speaker == "Peer" && !h.TipOnly);
            int x = (int)(portrait.X + portrait.W / 2), y = (int)(portrait.Y + portrait.H / 2);
            int sentBefore = input.Sent;
            if (!LiveClient.RouteHudPointer(null, 1, true, x, y, 0, false, false) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("CX did not take the portrait press.");
            // A target-frame cancellation must leave this chat grab alone.
            CX.Services.Camera.TabTargetFrame.CancelStandaloneDrag();
            if (!UiHost.HasPointerGrab) throw new InvalidDataException("Target frame released the chat portrait.");
            // The portrait acts on press. Chat's release reports whether a drag ended.
            LiveClient.RouteHudPointer(null, 1, false, x, y, 0, false, false);
            if (UiHost.HasPointerGrab) throw new InvalidDataException("CX retained the portrait grab.");
            // A queued reply must keep the identity CX chose before the player left.
            if (online) Deliver(input, rows[5]);
            var events = input.Events.ToArray();
            if (online && (!input.Events.TryDequeue(out var reply) || reply != ("reply", 7, (long)other, "Peer", "")))
                throw new InvalidDataException("Missing current portrait event before focus.");
            ChatSendCheck.Edge(input, true);
            if (input.Events.Count != 0) throw new InvalidDataException("A portrait duplicated the reply.");
            check(5, "/tp \"Peer\" ", ctrl: true);
            check(3, "");
            check(2, "");
            foreach (var row in events.Concat(input.Events)) clicks.Add([row.Kind, row.Code, row.Id, row.Name, row.Body]);
            ChatSendCheck.Edge(input, false);
            if (input.Events.Count != 0 || input.Sent != sentBefore)
                throw new InvalidDataException("Opening a Tell sent a message.");
        }
        int prior = ChatKnobs.TellOpen.V;
        try
        {
            ChatKnobs.TellOpen.SetTransient((int)TellAutoOpen.Off);
            ClickPeer(true);
            present();
            ClickPeer(false);
            Deliver(input, rows[1]);
            File.WriteAllBytes(path + ".clicks", JsonSerializer.SerializeToUtf8Bytes(clicks));
            Console.WriteLine("CX chat portrait click current=1 offline=0 prefill=2 messages=0");
        }
        finally { ChatKnobs.TellOpen.SetTransient(prior); }
        if (resolver.PlayerOfCreature(peer) != null) throw new InvalidDataException("Remote control did not retire.");
        Deliver(input, rows[2]);
        Expect(0x80000004, other);
        if (CX.Framework.ClientApi.Message() != IntPtr.Zero || CX.Engine.EngineFn.SendPartyAction != null)
            throw new InvalidOperationException("Offline chat test has an original party sender.");
        var requests = new List<object[]>();
        int sent = input.Sent;
        void Submit(string command, string? operation = null, int id = 0, long target = 0,
            string account = "", bool cancel = false)
        {
            check(0, "");
            check(8, command, command);
            check(cancel ? 2 : 0, "");
            var events = input.Events.ToArray();
            if (events.Length != (operation == null ? 2 : 3) || ChatService.WantsKey || input.Sent != sent)
                throw new InvalidDataException($"Wrong output for {command}, count={events.Length}.");
            ChatSendCheck.Edge(input, true);
            if (operation != null && input.Events.Dequeue() != (operation, id, target, account, ""))
                throw new InvalidDataException($"Wrong party owner or selected character for {command}.");
            ChatSendCheck.Edge(input, false);
            foreach (var row in events) requests.Add([row.Kind, row.Code, row.Id, row.Name, row.Body]);
        }
        Submit("/invite Selected Character", "invite", 0, 0x80000002, "Owned account");
        if (resolver.PlayerOfCreature(local) != null) throw new InvalidDataException("Local control did not retire.");
        int mode = ChatKnobs.TellOpen.V;
        try
        {
            ChatKnobs.TellOpen.SetTransient((int)TellAutoOpen.Off);
            ChatService.StartTell(same, other);
            ChatSendCheck.Edge(input, true);
            check(5, "/tp \"Peer\" ", ctrl: true);
            check(3, "");
            check(2, "");
            ChatSendCheck.Edge(input, false);
        }
        finally { ChatKnobs.TellOpen.SetTransient(mode); }
        Deliver(input, rows[3]);
        if (resolver.CreatureOf(8) != 0x80000023 || resolver.NameOf(8) != null ||
            resolver.ResolvePlayer("Guest") != 8 || resolver.PartyObjectOf("Guest") != null)
            throw new InvalidDataException("Guest acquired a selected PC.");
        Deliver(input, rows[4]);
        Submit("/invite Other Character", "invite", 7, 0x80000012, "Peer");
        Submit("/ACCEPT", "accept", 0, 0x7f000000);
        Submit("/invite");
        Submit("/invite Peer", "feedback", 106, -1);
        Submit("/invite Guest", "feedback", 106, -1);
        Deliver(input, rows[5]);
        Submit("/invite Other Character", "feedback", 106, -1);
        bool drafts = ChatKnobs.Drafts.V;
        try
        {
            ChatKnobs.Drafts.SetTransient(false);
            Submit("/accept", cancel: true);
        }
        finally { ChatKnobs.Drafts.SetTransient(drafts); }
        if (resolver.CreatureOf(7) != null || resolver.PlayerOfCreature(other) != null ||
            TellTarget.OfLine("Peer", 7, resolver).PlayerId != null)
            throw new InvalidDataException("Deleted player remained addressable.");
        Deliver(input, rows[7]);
        if (resolver.LocalIngestId() != null || resolver.OnlineNames().Count != 0 ||
            resolver.PartyObjectOf(same) != null || input.Events.Count != 0)
            throw new InvalidDataException("Roster clear left an identity or a message.");
        string output = Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".party";
        File.WriteAllBytes(output, JsonSerializer.SerializeToUtf8Bytes(requests));
        Console.WriteLine("CX chat party invite=2 accept=1 suppressed=4 cancel=clean feedback=3");
        Console.WriteLine("CX chat roster snapshots=8 player0=valid control=2 plate=peer guest=unselected duplicate=atomic delete=clean");
    }
}