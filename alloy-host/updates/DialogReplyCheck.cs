using System.Text;
using System.Text.Json;
using NWNAnalog.AlloyHost;
using CX.Framework;
using CX.Ui;

namespace CX.Services.Dialog;

public sealed unsafe partial class DialogService
{
    internal static void CheckWindow(ExtenderLog log, HookService hooks, bool reentry, Action present)
    {
        var before = UiHost.Windows.ToArray();
        if (!TextRig.Ready || !GameGate.InModule || WindowSnap.HasSource(WindowSnap.Order.Dialog))
            throw new InvalidDataException("Missing attached module or occupied dialog window.");
        void RejectDuplicate()
        {
            try { AttachWindow(log, hooks); }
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
        AttachWindow(log, hooks);
        var window = StandaloneWindow ?? throw new InvalidDataException("No CX dialog.");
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
                CheckMessages(window, present, input);
            else present();
        }
        finally
        {
            WindowInputs.PublishSession(true);
            ReleaseStandalone();
            ReleaseStandalone();
        }
        if (_open || _visible || _frame != null || _window != null || StandaloneActive || window.SuppressChords ||
            _replies.Length != 0 || _npcText.Length != 0 || WindowSnap.HasSource(WindowSnap.Order.Dialog) ||
            !before.SequenceEqual(UiHost.Windows))
            throw new InvalidDataException("Dialog registration or content survived release.");
        Console.WriteLine($"CX dialog window reentry={reentry} duplicate=refused hidden=admitted released=clean");
    }

    private static void CheckMessages(Window window, Action present, string input)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(input));
        using var notes = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var portraits = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(input + ".portraits"))!;
        if (portraits.Length != doc.RootElement.GetArrayLength()) throw new InvalidDataException("Missing speaker resources.");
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
                if (GameGate.InGame || !GameGate.InWorld || _frame == null || _windowAlpha <= 0 || window.W <= 0 ||
                    window.H <= 0 || _frame.ContentCount == 0 || UiHostService.Windows(window.DrawBand).VertN == 0)
                    throw new InvalidDataException($"Missing hidden-HUD dialog draw: inGame={GameGate.InGame} inWorld={GameGate.InWorld} alpha={_windowAlpha} width={window.W}.");
                if (_frame.PortraitResref != portrait || _frame.Pw <= 0 || _frame.TitleCount == 0)
                    throw new InvalidDataException("Missing CX portrait or speaker layout.");
                var list = UiHostService.Windows(window.DrawBand);
                int pics = 0;
                for (int i = 0; i < list.CmdN; i++)
                    if (list.Cmds[i].Kind == UiDrawKind.Portrait && list.Cmds[i].Tex != 0) pics++;
                Console.WriteLine($"CX dialog page={page} rows={ids.Length} name=matched portrait={portrait} commands={pics}");
            }
            Console.WriteLine("CX dialog pages rows=2,1 ordinal=0 hidden=drawn");
            DialogKnobs.Enabled.SetTransient(false);
            var source = doc.RootElement[0];
            byte[] entryText = WindowInputs.EncodeChat(source.GetProperty("body").GetString()!);
            bool custom = EntryStandalone(source.GetProperty("owner").GetUInt32(), source.GetProperty("speaker").GetUInt32(),
                entryText, source.GetProperty("name").GetString()!, portraits[0]);
            Console.WriteLine($"CX dialog disabled custom={custom} current={_npcText == Encoding.Latin1.GetString(entryText)} visible={_visible}");
        }
        finally
        {
            DialogKnobs.Anim.SetTransient(anim);
            DialogKnobs.Enabled.SetTransient(enabled);
            WindowInputs.ReleaseLanguage();
        }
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