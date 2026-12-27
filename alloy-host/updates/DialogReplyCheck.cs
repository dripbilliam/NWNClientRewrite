using System.Text;
using System.Text.Json;
using NWNAnalog.AlloyHost;
using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    internal static void CheckWindow(ExtenderLog log, HookService hooks, bool reentry, Action present, LiveArea area)
    {
        using var keyInputs = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var bindings = keyInputs.RootElement.GetProperty("keys").Deserialize<uint[]>()!;
        var chat = new ChatConnection();
        try
        {
            AttachWindow(log, hooks, bindings[2], bindings[2], LiveClient.PublishDialogReply, chat.CopyDialogText, area.ConversationArea, observe: false);
            throw new InvalidDataException("Accepted repeated key bindings.");
        }
        catch (ArgumentException e) when (e.Message == "Invalid dialog bindings.") { }
        var before = UiHost.Windows.ToArray();
        if (!TextRig.Ready || !GameGate.InModule || WindowSnap.HasSource(WindowSnap.Order.Dialog))
            throw new InvalidDataException("Missing attached module or occupied dialog window.");
        void RejectDuplicate()
        {
            try { AttachWindow(log, hooks, bindings[2], bindings[6], LiveClient.PublishDialogReply, chat.CopyDialogText, area.ConversationArea, observe: false); }
            catch (InvalidOperationException e) when (e.Message == "Dialog registration is occupied.") { return; }
            throw new InvalidDataException("Accepted a duplicate dialog owner.");
        }

        WindowSnap.Register(WindowSnap.Order.Dialog, SnapRectOut);
        try
        {
            RejectDuplicate();
            ReleaseStandalone();
            if (!WindowSnap.HasSource(WindowSnap.Order.Dialog) || !before.SequenceEqual(UiHost.Windows))
                throw new InvalidDataException("Dialog removed a foreign snap owner.");
        }
        finally { WindowSnap.Unregister(WindowSnap.Order.Dialog); }
        AttachWindow(log, hooks, bindings[2], bindings[6], LiveClient.PublishDialogReply, chat.CopyDialogText, area.ConversationArea, observe: !reentry);
        var window = StandaloneWindow ?? throw new InvalidDataException("No CX dialog.");
        var images = _portraits ?? throw new InvalidDataException("Missing dialog resource owner.");
        TexId atDisconnect = default;
        string heldName = string.Empty;
        try
        {
            RejectDuplicate();
            if (UiHost.Windows.Count != before.Length + 1 || !UiHost.Windows.Contains(window) ||
                !WindowSnap.HasSource(WindowSnap.Order.Dialog) || RustHost.DialogPaintBlocked(0, true) != 0 ||
                RustHost.DialogPaintBlocked(0, false) != 3 || _open || _visible)
                throw new InvalidDataException("CX dialog attachment or its atlas gate failed.");
            WindowInputs.PublishSession(true, hudHidden: true);
            if (GameGate.InGame || !GameGate.InWorld || RustHost.DialogPaintBlocked(0, true) != 0)
                throw new InvalidDataException("HUD visibility replaced dialog ownership.");
            if (Environment.GetEnvironmentVariable("NWNANALOG_DIALOG_PAGES") is { Length: > 0 } input)
            {
                atDisconnect = CheckMessages(ref window, ref images, present, input, log, hooks, area, !reentry, chat);
                heldName = TexRegistry.ResrefOf(atDisconnect);
                if (reentry) Close(); // ChatService's hard close, without another frame before teardown.
            }
            else present();
        }
        finally
        {
            WindowInputs.PublishSession(true);
            ReleaseStandalone();
            ReleaseStandalone();
        }
        if (!atDisconnect.IsNull)
        {
            if (!images.Held(heldName).IsNull ||
                TexRegistry.StateOf(atDisconnect) is not (TexState.Idle or TexState.Free))
                throw new InvalidDataException("A disconnected dialog retained its resident image.");
            Console.WriteLine($"CX dialog resident disconnect hardClose={reentry} released=clean");
        }
        if (_open || _visible || _frame != null || _window != null || StandaloneActive || window.SuppressChords ||
            _portraits != null || _reply != null || _windowCopy != 0 || _windowEscape != 0 || _windowClipboard != null ||
            _observation != null || StandaloneStats(1) != null || TextRig.RecordingPortrait != null ||
            LiveClient.DialogKey(bindings[6], false, true, false, true, false) || chat.Events.Count != 0 ||
            _replies.Length != 0 || _npcText.Length != 0 || WindowSnap.HasSource(WindowSnap.Order.Dialog) ||
            !before.SequenceEqual(UiHost.Windows))
            throw new InvalidDataException("Dialog registration or content survived release.");
        Console.WriteLine($"CX dialog window reentry={reentry} duplicate=refused hidden=admitted released=clean");
    }

    private static TexId CheckMessages(ref Window window, ref DialogPortrait art, Action present, string input,
        ExtenderLog log, HookService hooks, LiveArea area, bool observed, ChatConnection chat)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(input));
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var portraits = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(input + ".portraits"))!;
        if (portraits.Length != doc.RootElement.GetArrayLength()) throw new InvalidDataException("Missing speaker resources.");
        TexId previous = default;
        int entry = 0;
        bool enabled = DialogKnobs.Enabled.V, anim = DialogKnobs.Anim.V;
        WindowInputs.SetCodepage(notes.RootElement.GetProperty("single").Deserialize<int[]>()!);
        try
        {
            DialogKnobs.Enabled.SetTransient(true);
            DialogKnobs.Anim.SetTransient(false);
            foreach (var node in doc.RootElement.EnumerateArray())
            {
                uint owner = node.GetProperty("owner").GetUInt32(), speaker = node.GetProperty("speaker").GetUInt32();
                uint page = node.GetProperty("page").GetUInt32();
                byte[] text = WindowInputs.EncodeChat(node.GetProperty("body").GetString()!);
                uint[] ids = node.GetProperty("ids").Deserialize<uint[]>()!;
                byte[][] lines = node.GetProperty("lines").Deserialize<string[]>()!.Select(WindowInputs.EncodeChat).ToArray();
                string name = node.GetProperty("name").GetString()!, portrait = portraits[entry++];
                try { EntryStandalone(owner, speaker, text, name, "bad\0portrait"); throw new InvalidDataException("Bad portrait accepted."); }
                catch (ArgumentException) { }
                if (!EntryStandalone(owner, speaker, text, name, portrait) || _incomingSpeaker != null ||
                    name.Length == 0 || name != _speakerName || portrait != _portraitResref)
                    throw new InvalidDataException("CX did not read the current speaker.");
                if (StandaloneStock || !_open || !_visible || _dialogId != owner || _replies.Length != 0 ||
                    _npcText != Encoding.Latin1.GetString(text) || !window.SuppressChords)
                    throw new InvalidDataException($"CX dialog entry failed stock={StandaloneStock} open={_open} owner={_dialogId}.");
                RepliesStandalone(lines, ids, 0, page, 0);
                if (_pageId != page || _replies.Length != ids.Length || _frame?.Hits.Length != ids.Length)
                    throw new InvalidDataException("CX did not publish the current reply page.");
                for (int i = 0; i < ids.Length; ++i)
                    if (_replies[i].ServerIndex != ids[i] || !_replies[i].Selectable ||
                        _replies[i].Text != Encoding.Latin1.GetString(lines[i]))
                        throw new InvalidDataException("Dialog row no longer matches the server offer.");
                present();
                if (observed) CheckReport(node, portrait, drawn: true);
                else if (_observation != null || StandaloneStats(1) != null)
                    throw new InvalidDataException("Disabled diagnostics retained a report.");
                if (GameGate.InGame || !GameGate.InWorld || _frame == null || _windowAlpha <= 0 || window.W <= 0 ||
                    window.H <= 0 || _frame.ContentCount == 0 || UiHostService.Windows(window.DrawBand).VertN == 0)
                    throw new InvalidDataException($"Missing hidden-HUD dialog draw: inGame={GameGate.InGame} inWorld={GameGate.InWorld} alpha={_windowAlpha} width={window.W}.");
                if (_frame.PortraitResref != portrait || _frame.Pw <= 0 || _frame.TitleCount == 0)
                    throw new InvalidDataException("Missing CX portrait or speaker layout.");
                var held = art.Held(portrait);
                if (held.IsNull || TextRig.RecordingPortrait != null || TexRegistry.ResrefOf(held) != portrait)
                    throw new InvalidDataException("The CX dialog did not hold its requested portrait.");
                if (!previous.IsNull && held.Value != previous.Value)
                    throw new InvalidDataException("The same speaker acquired a different image across pages.");
                previous = held;
                // The first draw can enqueue a decode. Pump the actual CX frame and catalog.
                present();
                int texture = TextRig.ResolveSized(held, out int width, out int height);
                if (texture == 0 || width <= 0 || height <= 0 || _frame == null || art.Held(portrait).Value != held.Value)
                    throw new InvalidDataException("The catalog did not make the held portrait resident.");
                var list = UiHostService.Windows(window.DrawBand);
                int pics = 0;
                for (int i = 0; i < list.CmdN; i++)
                {
                    var cmd = list.Cmds[i];
                    if (cmd.Kind != UiDrawKind.Portrait || cmd.Tex != unchecked((uint)texture)) continue;
                    int v = cmd.First * VertexBatch.Floats;
                    if (cmd.Count != 6 || !cmd.Clip || cmd.Cw <= 0 || cmd.Ch <= 0 ||
                        list.Verts[v] + cmd.OffX != _frame.Pcx ||
                        list.Verts[v + 1] + cmd.OffY != _frame.Pcy + (_frame.PanelY + _frame.TitleH - _scroll))
                        throw new InvalidDataException("The held portrait missed the dialog body.");
                    ++pics;
                }
                if (pics != 1) throw new InvalidDataException($"Expected one CX dialog portrait, got {pics}.");
                Console.WriteLine($"CX dialog page={page} rows={ids.Length} name=matched portrait={portrait} commands={pics}");
            }

            var source = doc.RootElement[0];
            uint author = source.GetProperty("owner").GetUInt32(), actor = source.GetProperty("speaker").GetUInt32();
            string title = source.GetProperty("name").GetString()!;
            byte[] entryText = WindowInputs.EncodeChat(source.GetProperty("body").GetString()!);
            const string absent = "zz_no_dlg_74";
            if (!EntryStandalone(author, actor, entryText, title, absent))
                throw new InvalidDataException("Missing art lost the conversation.");
            present();
            present();
            if (!art.Held(portraits[0]).IsNull || !TexRegistry.Final(art.Held(absent)) ||
                TexRegistry.StateOf(previous) is not (TexState.Idle or TexState.Free))
                throw new InvalidDataException($"Previous dialog texture still held or missing image resolved: {TexRegistry.StateOf(previous)}.");
            var missing = UiHostService.Windows(window.DrawBand);
            for (int i = 0; i < missing.CmdN; ++i)
                if (missing.Cmds[i].Kind == UiDrawKind.Portrait)
                    throw new InvalidDataException("Missing speaker image reused a prior portrait.");
            LiveClient.CheckServerDismissal(area);
            if (_frame == null || _visible || _open || window.SuppressChords)
                throw new InvalidDataException("Server close lost the overlay fade or retained input.");
            present();
            if (_frame != null || !art.Held(absent).IsNull || TextRig.RecordingPortrait != null)
                throw new InvalidDataException("A closed dialog kept its image.");
            Console.WriteLine("CX dialog pages rows=2,1 ordinal=0 hidden=drawn portrait=matched missing=empty released=clean");
            CheckKeys(doc.RootElement, notes.RootElement, portraits[0], area, present, chat);
            CheckTermination(input, portraits[^1], window, area, present);
            var last = doc.RootElement[doc.RootElement.GetArrayLength() - 1];
            if (!EntryStandalone(last.GetProperty("owner").GetUInt32(), last.GetProperty("speaker").GetUInt32(),
                WindowInputs.EncodeChat(last.GetProperty("body").GetString()!), last.GetProperty("name").GetString()!, portraits[^1]))
                throw new InvalidDataException("Missing overlay before the stock handoff.");
            RepliesStandalone(last.GetProperty("lines").Deserialize<string[]>()!.Select(WindowInputs.EncodeChat).ToArray(),
                last.GetProperty("ids").Deserialize<uint[]>()!, 0, last.GetProperty("page").GetUInt32(), 0);
            present();
            present();
            // Hand a new page to stock before the previous overlay has faded.
            // The setting can change again between entry and reply dispatch.
            int stockPage = 0;
            foreach (var node in doc.RootElement.EnumerateArray())
            {
                uint owner = node.GetProperty("owner").GetUInt32(), speaker = node.GetProperty("speaker").GetUInt32();
                uint page = node.GetProperty("page").GetUInt32();
                byte[] text = WindowInputs.EncodeChat(node.GetProperty("body").GetString()!);
                string name = node.GetProperty("name").GetString()!;
                uint[] ids = node.GetProperty("ids").Deserialize<uint[]>()!;
                byte[][] lines = node.GetProperty("lines").Deserialize<string[]>()!.Select(WindowInputs.EncodeChat).ToArray();
                DialogKnobs.Enabled.SetTransient(false);
                string portrait = portraits[stockPage++];
                bool custom = EntryStandalone(owner, speaker, text, name, portrait);
                var stock = StockEntry;
                area.OpenConversation(stock.Body, stock.Name, stock.Portrait);
                DialogKnobs.Enabled.SetTransient(true);
                uint[] borrowed = ids.ToArray();
                LiveClient.DeliverDialogPage(area, node.GetProperty("version").GetInt32(), page, lines, borrowed, 0, 0);
                Array.Fill(borrowed, uint.MaxValue);
                Relayout();
                area.CheckStockPage(present);
                var offered = StockReplyRows.Current;
                if (custom || !StandaloneStock || !StandaloneOpen || _visible || _frame != null || StandaloneStats(1) != null ||
                    window.SuppressChords || !art.Held(portrait).IsNull || _incomingSpeaker != null ||
                    stock.Owner != owner || stock.Page != 0 || stock.Name != name || stock.Portrait != portrait ||
                    stock.Body != Encoding.Latin1.GetString(text) || StockEntry.Page != page || offered.Length != ids.Length)
                    throw new InvalidDataException("CX did not retain exclusive stock ownership through relayout.");
                for (int i = 0; i < ids.Length; i++)
                    if (offered.ServerIndex(i) != ids[i] || offered.Text(i) != Encoding.Latin1.GetString(lines[i]) ||
                        !offered.Selectable(i))
                        throw new InvalidDataException("Stock reply differed from the current server row.");
                Console.WriteLine($"CX stock handoff page={page} rows={offered.Length} current=True overlay=False");
                StockPick(offered.Length);
                if (!_open) throw new InvalidDataException("An invalid display row consumed the offer.");
                var point = area.ConversationPoint(0);
                int hit = area.ConversationHit(point.X, point.Y);
                if (hit != 0) throw new InvalidDataException("No first reply.");
                LiveClient.CheckDialogChoice(node.GetProperty("version").GetInt32(), owner, page, ids[hit], "stock", () =>
                {
                    if (area.ConversationHit(point.X, point.Y) != hit)
                        throw new InvalidDataException("Stock hit changed across rejection.");
                    StockPick(hit);
                    if (_open || !StandaloneStock) throw new InvalidDataException("Stock choice did not enter the wait state.");
                    StockPick(hit);
                });
                Console.WriteLine($"CX stock selected owner={owner} page={page} row={hit} waiting=True");
            }

            // Disconnect on stock with the same owner and page available on reentry.
            area.CheckStockRetirement();
            ReleaseStandalone();
            if (StandaloneStock || _open || _frame != null || _reply != null || _replies.Length != 0 || UiHost.Windows.Contains(window))
                throw new InvalidDataException("Stock dialog content survived disconnect.");
            if (_windowClipboard != null || chat.Events.Count != 0) throw new InvalidDataException("Stale dialog clipboard.");
            var nextChat = new ChatConnection();
            var activeKeys = notes.RootElement.GetProperty("keys").Deserialize<uint[]>()!;
            AttachWindow(log, hooks, activeKeys[2], activeKeys[6], LiveClient.PublishDialogReply, nextChat.CopyDialogText, area.ConversationArea, observe: true);
            window = StandaloneWindow ?? throw new InvalidDataException("Missing reattached window.");
            art = _portraits ?? throw new InvalidDataException("Missing reattached portrait owner.");
            if (StandaloneStock || StockReplyRows.Current.Length != 0 || StandaloneOpen || StandaloneVisible)
                throw new InvalidDataException("A new session inherited the old stock owner.");
            try { _ = StockEntry; throw new InvalidDataException("Read a stale stock entry."); }
            catch (InvalidOperationException e) when (e.Message == "No stock dialog entry.") { }
            try { RepliesStandalone([], [], 0, 0, 0); throw new InvalidDataException("Accepted replies before a new entry."); }
            catch (InvalidOperationException e) when (e.Message == "No current dialog entry.") { }
            Console.WriteLine("CX stock restart empty=True stale=refused");
            DialogKnobs.Enabled.SetTransient(true);
            if (!EntryStandalone(author, actor, entryText, title, portraits[0]))
                throw new InvalidDataException("Dialog did not resume after the stock page.");
            var initialIds = source.GetProperty("ids").Deserialize<uint[]>()!;
            uint initialPage = source.GetProperty("page").GetUInt32();
            LiveClient.DeliverDialogPage(area, source.GetProperty("version").GetInt32(), initialPage,
                source.GetProperty("lines").Deserialize<string[]>()!.Select(WindowInputs.EncodeChat).ToArray(), initialIds, 0, 0);
            present();
            present();
            if (StandaloneStock || StockReplyRows.Current.Length != 0 || !_visible || !window.SuppressChords)
                throw new InvalidDataException("Stock rows survived the return to CX.");
            CheckCopy(nextChat, activeKeys[6], FirstMessage);
            if (chat.Events.Count != 0) throw new InvalidDataException("Old window received a copy after release.");
            CheckReport(source, portraits[0], drawn: true);
            Relayout();
            CheckReport(source, portraits[0], drawn: false);
            present();
            var report = CheckReport(source, portraits[0], drawn: true);
            var second = report.GetProperty("rows")[1];
            int px = second.GetProperty("x").GetInt32(), py = second.GetProperty("y").GetInt32();
            if (UiHost.HitTest(px, py) != window || HitTestContent(_frame, px, py) != 1)
                throw new InvalidDataException("CX missed its second reply.");
            LiveClient.CheckDialogChoice(source.GetProperty("version").GetInt32(), author, initialPage, initialIds[1], "overlay", () =>
            {
                if (_frame == null || HitTestContent(_frame, px, py) != 1)
                    throw new InvalidDataException("Overlay hit changed across rejection.");
                if (!UiHost.DispatchMouseButton(true, 1, px, py) || !UiHost.DispatchMouseButton(false, 1, px, py) || _open)
                    throw new InvalidDataException("CX did not take the real reply button pair.");
            });
            Console.WriteLine($"CX dialog report observed={observed} vertices={report.GetProperty("vertices").GetInt32()} stale=refused pick=matched");
            var live = art.Held(portraits[0]);
            if (!TexRegistry.Resident(live)) throw new InvalidDataException("Missing portrait before disconnect.");
            return live;
        }
        finally
        {
            DialogKnobs.Anim.SetTransient(anim);
            DialogKnobs.Enabled.SetTransient(enabled);
            WindowInputs.ReleaseLanguage();
        }
    }

    private static JsonElement CheckReport(JsonElement node, string portrait, bool drawn)
    {
        int serial = node.GetProperty("version").GetInt32();
        var report = JsonSerializer.SerializeToElement(StandaloneStats(serial)
            ?? throw new InvalidDataException("No attached dialog report."));
        var rows = report.GetProperty("rows");
        var ids = node.GetProperty("ids");
        int vertices = report.GetProperty("vertices").GetInt32();
        if (!report.GetProperty("open").GetBoolean() || !report.GetProperty("visible").GetBoolean() ||
            report.GetProperty("serial").GetInt32() != serial ||
            report.GetProperty("owner").GetUInt32() != node.GetProperty("owner").GetUInt32() ||
            report.GetProperty("page").GetUInt32() != node.GetProperty("page").GetUInt32() ||
            report.GetProperty("speakerName").GetString() != node.GetProperty("name").GetString() ||
            report.GetProperty("text").GetString() != Encoding.Latin1.GetString(WindowInputs.EncodeChat(node.GetProperty("body").GetString()!)) ||
            report.GetProperty("portrait").GetString() != portrait || rows.GetArrayLength() != ids.GetArrayLength() ||
            (drawn ? vertices <= 0 : vertices != 0))
            throw new InvalidDataException($"Invalid dialog report at receipt {serial} drawn={drawn} vertices={vertices}.");
        for (int i = 0; i < ids.GetArrayLength(); ++i)
        {
            var row = rows[i];
            if (row.GetProperty("id").GetUInt32() != ids[i].GetUInt32() || !row.GetProperty("selectable").GetBoolean() ||
                row.GetProperty("hit").GetBoolean() != drawn)
                throw new InvalidDataException("Report lost a reply or retained a stale hit.");
        }
        return report;
    }

    private const string FirstMessage = "FIRST_ENTRY Hello <FirstName>, <CUSTOM77>.\nChoose a server reply.";
    private const string NextMessage = "SECOND_ENTRY Your reply reached the native server.";

    private static void CheckCopy(ChatConnection chat, uint copy, string expected)
    {
        if (chat.Events.Count != 0 || !LiveClient.DialogKey(copy, false, true, false, true, false) ||
            !chat.Events.TryDequeue(out var item) || item != ("copy", 0, -1L, "", expected) ||
            chat.Events.Count != 0 || !_open)
            throw new InvalidDataException($"Unexpected CX clipboard output on stock={StandaloneStock}, expected {expected.Length} characters.");
    }

    private static void SelectFirstWord()
    {
        var f = _frame ?? throw new InvalidDataException("Missing dialog selection frame.");
        var face = Face() ?? throw new InvalidDataException("No dialog selection font.");
        int y = (int)(f.PanelY + f.TitleH + f.NpcTop - _scroll + face.LineHeight / 2);
        int Gap(int offset)
        {
            for (int x = (int)MathF.Ceiling(f.NpcX); x <= f.NpcX + f.NpcW; ++x)
                if (OverNpcText(f, x, y) && NpcHitIndex(f, x, y) == offset) return x;
            throw new InvalidDataException($"No dialog gap at {offset}.");
        }
        int start = Gap(0), end = Gap(5);
        if (UiHost.HitTest(start, y) != _window ||
            !LiveClient.RouteHudPointer(null, 1, true, start, y, 0, false, false) || _grab != Grab.SelectText)
            throw new InvalidDataException("Missing CX selection press.");
        LiveClient.RouteHudPointer(null, 0, false, end, y, 0, false, false);
        if (!LiveClient.RouteHudPointer(null, 1, false, end, y, 0, false, false) ||
            _grab != Grab.None || _sel.Anchor != 0 || _sel.Cursor != 5)
            throw new InvalidDataException($"CX selection not released at 5: {_sel.Anchor} to {_sel.Cursor}.");
    }

    private static void CheckKeys(JsonElement pages, JsonElement inputs, string portrait, LiveArea area, Action present,
        ChatConnection chat)
    {
        var keys = inputs.GetProperty("keys").Deserialize<uint[]>()!;
        var digits = inputs.GetProperty("dialog_digits").Deserialize<uint[]>()!;
        uint escape = keys[2], copy = keys[6];
        bool Key(uint code, bool ctrl = false) => LiveClient.DialogKey(code, false, ctrl, false, true, false);
        if (CX.Engine.EngineFn.SdlSetClipboardText != null)
            throw new InvalidDataException("Tests require an isolated clipboard.");
        if (RustHost.DialogClassifyKey(true, true, escape, false).Kind != 0 ||
            RustHost.DialogClassifyKey(true, true, copy, true).Kind != 0)
            throw new InvalidDataException("Changed the original SDL classifier.");
        foreach (bool stock in new[] { false, true })
        {
            DialogKnobs.Enabled.SetTransient(!stock);
            foreach (string action in new[] { "one", "two", "abort", "continue" })
            {
                bool more = action == "continue";
                var node = pages[more ? 1 : 0];
                uint owner = node.GetProperty("owner").GetUInt32(), speaker = node.GetProperty("speaker").GetUInt32();
                uint page = node.GetProperty("page").GetUInt32();
                int serial = node.GetProperty("version").GetInt32();
                var ids = node.GetProperty("ids").Deserialize<uint[]>()!;
                var body = WindowInputs.EncodeChat(node.GetProperty("body").GetString()!);
                var lines = node.GetProperty("lines").Deserialize<string[]>()!.Select(WindowInputs.EncodeChat).ToArray();
                if (EntryStandalone(owner, speaker, body, node.GetProperty("name").GetString()!, portrait) == stock)
                    throw new InvalidDataException("Dialog keyboard owner changed.");
                if (stock) area.OpenConversation(StockEntry.Body, StockEntry.Name, StockEntry.Portrait);
                LiveClient.DeliverDialogPage(area, serial, page, lines, ids, 0, more ? 1 : 0);
                if (stock) area.CheckStockPage(present, ending: true);
                else present();
                if (LiveClient.DialogKey(digits[1], false, false, false, false, false) ||
                    LiveClient.DialogKey(digits[1], false, false, false, true, true) || !_open)
                    throw new InvalidDataException("A background dialog or focused chat took a key.");
                if (Key(copy) || LiveClient.DialogKey(copy, false, true, false, false, false) ||
                    LiveClient.DialogKey(copy, false, true, false, true, true) || !_open ||
                    SelectableText.Copy(_npcText) || chat.Events.Count != 0)
                    throw new InvalidDataException("Unexpected clipboard access without an active Ctrl+C.");
                CheckCopy(chat, copy, more ? NextMessage : FirstMessage);
                if (!stock && action == "one")
                {
                    SelectFirstWord();
                    CheckCopy(chat, copy, "FIRST");
                }
                if (!Key(digits[0]) || !_open)
                    throw new InvalidDataException("An out-of-range number changed the current page.");
                bool abort = action == "abort";
                if (abort) CheckServerEscape(escape, stock, area);
                int row = action == "two" ? 1 : 0;
                if (!Key(abort || more ? escape : digits[row + 1]) || _open)
                    throw new InvalidDataException($"CX missed {action} on stock={stock}.");
                if (!abort && !more && !Key(digits[1]))
                    throw new InvalidDataException("Pending reply passed a key through.");
                LiveClient.CheckKeyOutput(area, serial, owner, page, abort ? uint.MaxValue : ids[row], abort);
                if (Key(digits[1]) || Key(copy, true) || chat.Events.Count != 0)
                    throw new InvalidDataException("A retired dialog handled a key.");
                present();
            }
            Console.WriteLine($"CX dialog keys stock={stock} digits=2 abort=1 continue=1 copy=queued selection={(!stock)} focus=matched");
        }
        DialogKnobs.Enabled.SetTransient(true);
    }

    private static void CheckTermination(string input, string portrait, Window window, LiveArea area, Action present)
    {
        using var endDoc = JsonDocument.Parse(File.ReadAllBytes(input + ".end"));
        var entry = endDoc.RootElement;
        uint owner = entry.GetProperty("owner").GetUInt32(), speaker = entry.GetProperty("speaker").GetUInt32();
        uint page = entry.GetProperty("page").GetUInt32();
        int serial = entry.GetProperty("version").GetInt32();
        var body = WindowInputs.EncodeChat(entry.GetProperty("body").GetString()!);
        string name = entry.GetProperty("name").GetString()!;
        if (entry.GetProperty("ids").GetArrayLength() != 0 || entry.GetProperty("lines").GetArrayLength() != 0)
            throw new InvalidDataException("Expected an authored page without reply links.");
        foreach (bool stock in new[] { false, true })
        {
            string label = "";
            foreach (bool offered in new[] { false, true })
            {
                DialogKnobs.Enabled.SetTransient(!stock);
                if (EntryStandalone(owner, speaker, body, name, portrait) == stock)
                    throw new InvalidDataException("Wrong owner for the ending.");
                if (stock) area.OpenConversation(StockEntry.Body, StockEntry.Name, StockEntry.Portrait);
                // First use the authored empty page, then the explicit server
                // offer from the end trial with the very same display text and ID.
                LiveClient.DeliverDialogPage(area, serial, page, offered ? [WindowInputs.EncodeChat(label)] : [],
                    offered ? [uint.MaxValue] : [], 0, offered ? 1 : 0);
                if (_node != (offered ? NodeKind.Continue : NodeKind.EndDialog) ||
                    _replies.Length != 1 || _replies[0].ServerIndex != uint.MaxValue || !_replies[0].Selectable)
                    throw new InvalidDataException("Unexpected CX ending classification.");
                if (!offered) label = _replies[0].Text;
                if (label.Length == 0 || _replies[0].Text != label)
                    throw new InvalidDataException("Ending label changed.");
                if (stock)
                {
                    area.CheckStockPage(present, ending: true);
                    var pos = area.ConversationPoint(0);
                    int hit = area.ConversationHit(pos.X, pos.Y);
                    if (hit != 0) throw new InvalidDataException("End row missed.");
                    LiveClient.PickStockReply(hit);
                    LiveClient.PickStockReply(hit);
                }
                else
                {
                    present();
                    present();
                    var frame = _frame ?? throw new InvalidDataException("Missing end window.");
                    var row = frame.Hits.Single(r => r.Index == 0);
                    int x = (int)(row.X + row.W * .5f);
                    int y = (int)(frame.PanelY + frame.TitleH + row.Y + row.H * .5f - _scroll);
                    if (UiHost.HitTest(x, y) != window || HitTestContent(frame, x, y) != 0 ||
                        !LiveClient.RouteHudPointer(null, 1, true, x, y, 0, false, false) ||
                        !LiveClient.RouteHudPointer(null, 1, false, x, y, 0, false, false))
                        throw new InvalidDataException("End window missed.");
                }
                if (_open || (!offered && (_visible || window.SuppressChords)))
                    throw new InvalidDataException("CX did not relinquish the end row.");
                LiveClient.CheckEndOutput(area, serial, owner, page, offered);
                if (_open || _visible || window.SuppressChords || StandaloneStock || (_frame != null) == stock ||
                    area.ConversationDraws != 0 || area.ConversationCaptured || area.ConversationHit(0, 0) != -2)
                    throw new InvalidDataException("Ending kept input or skipped the normal CX fade.");
                present();
                if (_frame != null || !_portraits!.Held(portrait).IsNull)
                    throw new InvalidDataException("End frame or portrait survived its final draw.");
                Console.WriteLine($"CX ending stock={stock} offered={offered} local={!offered} retired=True");
            }
        }
        DialogKnobs.Enabled.SetTransient(true);
    }

    internal readonly ref partial struct StockReplyRows
    {
        // The two texts can be supplied directly from the installed conversation.
        internal static void Check(string first, string second)
        {
            if (Current.Length != 0) throw new InvalidDataException("Rows before the first dialog.");
            var offered = new StockReplyRows(MakeReplies([first, second], [0, 1], 0));
            var next = new StockReplyRows(MakeReplies([second], [1], 0));
            var history = new StockReplyRows(MakeReplies([second, first], [0xfffffffe, 0x80000008], 1));
            var end = new StockReplyRows(MakeReplies([], [], 0));

            if (offered.Length != 2 || !ReferenceEquals(first, offered.Text(0)) ||
                !ReferenceEquals(second, offered.Text(1)) || !offered.Selectable(0) || !offered.Selectable(1) ||
                offered.ServerIndex(0) != 0 || offered.ServerIndex(1) != 1 ||
                next.Length != 1 || next.ServerIndex(0) != 1 || !ReferenceEquals(next.Text(0), second) ||
                !next.Selectable(0) || history.Length != 2 || !history.Selectable(0) || history.Selectable(1) ||
                history.ServerIndex(0) != 0xfffffffe || history.ServerIndex(1) != 0x80000008 ||
                end.Length != 1 || !end.Selectable(0) || end.ServerIndex(0) != uint.MaxValue ||
                end.Text(0) != EndDialogLabel || Current.Length != 0)
                throw new InvalidDataException("CX dialog reply rows changed.");
            try { _ = next.Text(1); throw new InvalidDataException("Read past the new page."); }
            catch (IndexOutOfRangeException) { }
            Console.WriteLine("CX dialog rows passed: two offers, next page, history, local End and bounds.");

            // No game GUI is available in this process. Test the upstream gate
            // and its dispatch directly, without manufacturing a GUI pointer.
            var callbacks = MakeCallbacks();
            RustHost.DialogRegisterCallbacks(in callbacks);
            try
            {
                byte reason = RustHost.DialogPaintBlocked(0, hasAtlas: true);
                RustHost.DialogDispatchShowEntry(0, 0, 0, 0);
                RustHost.DialogDispatchShowReplies(0, 0, 0, 0, 0, 0, 0);
                if (reason != 1 || !_engineOwns || _open || Current.Length != 0)
                    throw new InvalidDataException("Unexpected original-game dialog dispatch without a GUI.");
                Console.WriteLine("CX original dispatch: no GUI, stock selected, no published rows.");
            }
            finally { RustHost.DialogRegisterCallbacks(default); }
        }
    }
}