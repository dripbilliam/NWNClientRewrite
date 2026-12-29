using System.Text.Json;
using CX.Services.Chat;
using CX.Ui;
using CX.Services.Chat.Core;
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

    private static void Press(int x, int y)
    {
        UiHost.DispatchMouseMotion(x, y);
        if (!UiHost.DispatchMouseButton(true, UiInputService.SdlButtonLeft, x, y) || !UiHost.HasPointerGrab)
            throw new InvalidDataException($"Quick Chat did not take a press at {x},{y}.");
    }

    private static void Select(ChatConnection input, int child, long revision)
    {
        var p = VoiceMenu.Panel;
        int row = Array.FindIndex(p.Entries, e => e.Index == child);
        int x = (int)(p.X + p.W / 2);
        int y = Enumerable.Range((int)p.Y, (int)p.H).First(py => p.RowAt(py) == row);
        Press(x, y);
        UiHost.DispatchMouseButton(false, UiInputService.SdlButtonLeft, x, y);
        if (UiHost.HasPointerGrab || !input.Events.TryDequeue(out var click) ||
            click != ("voice", child, revision, "", "") || input.Events.Count != 0)
            throw new InvalidDataException($"Quick Chat lost child {child} on revision {revision}.");
    }

    private static void Refuse(ChatConnection input, long revision)
    {
        try { input.SetVoicePage(revision, null); }
        catch (InvalidOperationException e) when (e.Message == "Stale Quick Chat category.") { return; }
        throw new InvalidDataException("Quick Chat accepted an old revision.");
    }

    internal static void Run(ChatConnection input, Action present, uint escape, uint copy)
    {
        var pages = Installed();
        var before = UiHost.Windows.ToArray();
        var mode = ChatKnobs.Voice.Own;
        var scale = ChatKnobs.VoiceScale.Own;
        var p = VoiceMenu.Panel;
        void Page(long revision, (byte Hotkey, string Text)[] children, int count)
        {
            input.SetVoicePage(revision, children);
            var shown = p.Entries;
            Refuse(input, revision);
            present();
            // VoicePanelCore starts its fade on the first positive clock step.
            for (int i = 0; i < 6 && (i == 0 || p.Alpha <= 0); ++i)
            {
                if (p.Alpha <= 0) Thread.Sleep(20);
                present();
            }
            if (!p.Open || p.Hidden || p.Alpha <= 0 || input.VoiceVertices <= 0 || !ReferenceEquals(shown, p.Entries) ||
                shown.Length != count || shown.Any(e => children[e.Index] != ((byte)e.Key, e.Text)))
                throw new InvalidDataException($"Voice revision={revision} open={p.Open} rows={shown.Length} hidden={p.Hidden} alpha={p.Alpha} vertices={input.VoiceVertices} band={input.VoiceWindow?.DrawBand}.");
        }

        try
        {
            if (UiHost.HasPointerGrab || pages[0].Length != 5 || pages[1].Length != 9 || input.Events.Count != 0)
                throw new InvalidDataException("Missing installed Quick Chat pages or stale input.");
            ChatKnobs.Voice.SetTransient(ChatKnobs.VoiceOverlay);
            input.InstallVoice();
            var owner = input.VoiceWindow ?? throw new InvalidDataException("Quick Chat window missing.");
            var windows = UiHost.Windows.ToArray();
            var select = p.Select;
            var second = new ChatConnection();
            try
            {
                second.AdmitChatArea(escape, copy, (_, _, _) =>
                    throw new InvalidDataException("Dialog admission ran after a rejected Quick Chat registration."));
                throw new InvalidDataException("A second voice connection took the active window.");
            }
            catch (InvalidOperationException e) when (e.Message == "Missing or occupied voice menu catalog.") { }
            if (!ChatService.StandaloneAreaActive || second.VoiceWindow != null || second.Events.Count != 0 ||
                !ReferenceEquals(input.VoiceWindow, owner) || !UiHost.Windows.Contains(owner) ||
                !windows.SequenceEqual(UiHost.Windows) || select == null || !ReferenceEquals(select, p.Select))
                throw new InvalidDataException("Failed Quick Chat admission changed the active area or window.");
            Page(1, pages[0], 5);
            Select(input, Array.FindIndex(pages[0], e => e.Hotkey == 'W'), 1);
            Page(2, pages[1], 9);
            int heal = Array.FindIndex(pages[1], e => e.Hotkey == 'D');
            Select(input, heal, 2);
            Console.WriteLine("CX rejected duplicate Quick Chat before dialog and retained the active area, window and W/D selections.");

            // A lost translation must leave the following child's original index intact.
            var missing = pages[1].ToArray();
            missing[0].Text = "";
            Page(3, missing, 8);
            if (p.Entries[0].Index != 1) throw new InvalidDataException("Quick Chat renumbered an untranslated row.");
            Select(input, heal, 3);
            ChatKnobs.Voice.SetTransient(ChatKnobs.VoiceFloating);
            ChatKnobs.VoiceScale.SetTransient(1.25f);
            Page(4, pages[0], 5);
            var spot = (ChatKnobs.VoiceX.V, ChatKnobs.VoiceY.V, ChatKnobs.VoicePlaced.V);
            int dx = (int)(p.X + p.W / 2), dy = (int)(p.Y + p.TitleH / 2);
            Press(dx, dy);
            UiHost.DispatchMouseMotion(dx + 20, dy + 10);
            if (!p.Dragging) throw new InvalidDataException("Missing floating voice drag.");
            input.SetVoicePage(5, null);
            present();
            UiHost.DispatchMouseButton(false, UiInputService.SdlButtonLeft, dx + 20, dy + 10);
            if (p.Open || p.Dragging || VoiceMenu.Covers(p.X + 2, p.Y + 2) || UiHost.HasPointerGrab ||
                spot != (ChatKnobs.VoiceX.V, ChatKnobs.VoiceY.V, ChatKnobs.VoicePlaced.V))
                throw new InvalidDataException("Closed Quick Chat still takes input.");
            Page(6, pages[0], 5);
            Press((int)(p.X + p.W / 2), (int)(p.Y + p.TitleH / 2));
            if (!p.Dragging) throw new InvalidDataException("Missing reopened voice drag.");
        }
        finally
        {
            input.ReleaseVoice();
            ChatKnobs.Voice.SetTransient(mode);
            ChatKnobs.VoiceScale.SetTransient(scale);
        }
        Refuse(input, 7);
        if (!before.SequenceEqual(UiHost.Windows) || UiHost.HasPointerGrab || p.Open || p.Dragging || p.Alpha != 0 ||
            p.Entries.Length != 0 || p.Select != null || input.Events.Count != 0 || input.VoicePage != null || input.VoiceVertices != 0)
            throw new InvalidDataException("Quick Chat outlived its owner.");
        Console.WriteLine("CX voice root=5 combat=9 missing=8 indices=preserved stale=refused grab=retired");
    }
}
