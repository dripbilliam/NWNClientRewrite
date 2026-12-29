#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Chat.Core;
using CX.Services.Chat.Render;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Chat;

public sealed unsafe partial class ChatService
{
    private sealed class Session(ChatConnection input, EditorKeys keys)
    {
        internal readonly ChatConnection Input = input;
        internal readonly EditorKeys Keys = keys;
        internal readonly CX.Services.Camera.PhotoPanel.Editor Photo = keys.Photo(input);
        internal readonly Action<string>? PriorNotice = Notice.Sink;
        internal readonly bool PriorFocus = UiInputService.AppFocused;
        internal readonly SlashChord Slash = new();
        internal Window? Above;
        internal ChatPortraits? BelowArt, AboveArt;

        internal Skin? WindowSkin;
        internal TexRegistry.ITextureFiles? ArtCatalog;

        internal void ReleaseAreaArt()
        {
            WindowSkin?.ReleaseStandalone();
            WindowSkin = null;
            if (ArtCatalog != null) _settings.Panel.ReleaseStandaloneArt();
            ArtCatalog = null;
            BelowArt?.Dispose();
            AboveArt?.Dispose();
            BelowArt = AboveArt = null;
        }
        internal bool Area;
        internal (int Hour, int MinutesPerHour) Clock = (-1, 0);
    }

    private static Session? _session;
    internal static bool StandaloneActive => _session != null;
    internal static bool StandaloneAreaActive => _session?.Area == true;
    internal static string StandaloneChannelLabel(uint strref) =>
        _session is { Area: true } active ? active.Input.ChannelLabel(strref) :
        throw new InvalidOperationException("Retired chat language table.");
    internal static ChatPortraits? MainRecorder => MainWindow?.AboveNui == true ? _session?.AboveArt : _session?.BelowArt;
    internal static bool OwnsStandaloneWindow(Window? w) =>
        w != null && _session is { } session && (w == _uiWindow || w == session.Above);

    // Both the CX store and its static listener live for the whole process.
    // Neither may retain a particular connection after ResetSession.
    private static bool _observing;
    private static void ObserveWindowChat()
    {
        if (_observing) return;
        _store.AddObserver(OnIngest);
        _observing = true;
    }

    private static void AttachChatSurfaces(Func<bool> behind)
    {
        var session = _session ?? throw new InvalidOperationException("No chat session.");
        (_uiWindow, session.Above) = NewSurfaces(behind);
        UiHost.AddChordConsumer(session.Slash);
    }

    internal static void InstallStandalone(ExtenderLog log, HookService hooks, ChatConnection input, ReadOnlySpan<int> keys)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(hooks);
        ArgumentNullException.ThrowIfNull(input);
        if (StandaloneActive || _log != null || _layout != null || _uiWindow != null ||
            WindowSnap.HasSource(WindowSnap.Order.Chat))
            throw new InvalidOperationException("Chat registration is occupied.");
        if (!GuiPass.HasWindowInput || !GuiPass.Capturing || !GameGate.InModule || TexRegistry.TextureFiles == null)
            throw new InvalidOperationException("Missing chat area or GUI.");
        var session = new Session(input, EditorKeys.Read(keys));
        if (!session.Slash.WantsKey(keys[18])) throw new InvalidDataException("Missing chat chord.");
        _session = session;
        try
        {
            new ChatService().Initialize(log, hooks);
            if (_layout == null || _uiWindow == null || session.Above == null ||
                !UiHost.Windows.Contains(_uiWindow) || !UiHost.Windows.Contains(session.Above) ||
                !WindowSnap.HasSource(WindowSnap.Order.Chat))
                throw new InvalidOperationException("CX declined chat admission.");
            _playerResolver = input;
        }
        catch { ReleaseStandalone(); throw; }
    }

    // The private shared skin first becomes available inside Arm on the lower
    // chat surface. The upper surface draws the already-probed look.
    internal static TexRegistry.ITextureFiles? ChatCatalog(Skin skin)
    {
        if (_session is not { Area: true, BelowArt: { } owner } session ||
            !ReferenceEquals(TextRig.RecordingPortrait, owner)) return null;
        if (session.ArtCatalog == null || !ReferenceEquals(session.ArtCatalog, TexRegistry.TextureFiles))
            throw new InvalidOperationException("Chat lost its area catalog.");
        if (session.WindowSkin != null && !ReferenceEquals(session.WindowSkin, skin))
            throw new InvalidOperationException("Unexpected second chat skin.");
        session.WindowSkin = skin;
        return session.ArtCatalog;
    }

    internal static void BeginStandaloneArea()
    {
        if (_session is not { Area: false } session || !GameGate.InModule || TexRegistry.TextureFiles == null)
            throw new InvalidOperationException("No new area for chat.");
        DirtyAll();
        try
        {
            session.ArtCatalog = TexRegistry.TextureFiles;
            _settings.Panel.BindStandaloneArt();
            ChatSkin.Rearm();
            session.BelowArt = new ChatPortraits(_uiWindow!);
            session.AboveArt = new ChatPortraits(session.Above!);
            BindModelConsole(true);
            session.Area = true;
        }
        catch { session.ReleaseAreaArt(); throw; }
    }

    internal static void SetStandaloneForeground(bool focused)
    {
        if (!StandaloneActive) throw new InvalidOperationException("No chat session for focus.");
        RustHost.UiSetAppFocused(focused);
    }

    internal static void StandaloneFocusLost() => _uiWindow?.OnFocusLost?.Invoke();

    private static void ReleaseAreaFrames()
    {
        _wasInModule = _booted = false;
        Array.Clear(_lastBuilt);
        ChatRenderer.Publish([]);
    }

    internal static void ReleaseStandaloneArea()
    {
        if (_session is not { Area: true } session) return;
        BindModelConsole(false);
        StandaloneFocusLost();
        // The normal window close drains first. Once detached, anything left
        // belongs to the old area and cannot be delivered on the next one.
        session.Input.Events.Clear();
        session.Input.SetRoster(uint.MaxValue, []);
        session.ReleaseAreaArt();
        session.Area = false;
        ReleaseAreaFrames();
    }

    internal static void ReleaseStandalone()
    {
        if (_session is not { } session) return;
        try
        {
            // On disconnect CX drops the typing latch without sending another request.
            if (_layout != null) ResetSession();
        }
        finally
        {
            if (session.Area) BindModelConsole(false);
            session.Input.Events.Clear();
            session.Input.SetRoster(uint.MaxValue, []);
            session.ReleaseAreaArt();
            UiHost.RemoveChordConsumer(session.Slash);
            if (_uiWindow != null) UiHost.Unregister(_uiWindow);
            if (session.Above != null) UiHost.Unregister(session.Above);
            WindowSnap.UnregisterPlacing(AnyWindowPlacing);
            WindowSnap.Unregister(WindowSnap.Order.Chat);
            if (Notice.Sink == EchoLocal) Notice.Sink = session.PriorNotice;
            RustHost.UiSetAppFocused(session.PriorFocus);
            _uiWindow = null;
            _layout = null;
            _playerResolver = null;
            _session = null;
            _log = null;
            ChatKnobs.HistSave.Changed = null;
            ChatKnobs.TellName.Changed = null;
            ChatKnobs.StretchTop.Changed = null;
            _histPath = "";
            Edit.LoadHistory([]);
            _eatEcho = 0;
            _hoverIndex = -1;
            _clicks = 0;
            _anyTabDrag = false;
            _lastMx = _lastMy = -1;
            ReleaseAreaFrames();
            SyncWindowFaces();
            if (_panelPx > 0) TextRig.ReleaseFace(_panelPx, SettingsFaceOwner);
            if (_panelSmallPx > 0 && _panelSmallPx != _panelPx) TextRig.ReleaseFace(_panelSmallPx, SettingsFaceOwner);
            _panelPx = _panelSmallPx = 0;
            _panelBatch = null;
            _appliedEpoch = -1;
            _appliedScale = float.NaN;
        }
    }
}
#endif