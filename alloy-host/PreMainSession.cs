using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Engine;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Graphics;
using CX.Rhi;
using CX.Services.Radial;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// This lifetime precedes login and can recur after leaving a module.
// Nothing from the last module, even a camera, is valid here.
public static unsafe partial class LiveClient
{
    private static StartupStatus? _startupStatus;

    private static void ReleaseStartupStatus()
    {
        var status = _startupStatus;
        _startupStatus = null;
        status?.Dispose();
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StartupDraw(int width, int height, double delta, double scale, byte* text, int completed, int total)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _resources != null || _area != null || GameGate.InModule || _deviceConnection >= 0 ||
                _nui != null || _config != null || MovieFrame.StandaloneRows.Ok)
                throw new InvalidOperationException("Invalid startup status admission.");
            var vk = _vk!;
            int status = BeginPanelFrame(vk, ref width, ref height, delta, scale, false, beforeCatalog: true);
            if (status != 0) return status;
            _startupStatus ??= new StartupStatus(_log!);
            _startupStatus.Update(Text(text), completed, total);
            _startupStatus.Queue(width, height);
            int frames = PresentPanelFrame(vk, false, false);
            try { _startupStatus.Presented(); }
            finally { EndPanelFrame(vk, frames); }
            return _window!.TryPlaceBelow(ref width, ref height, true) ? 0 : 3;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int StartupClose()
    {
        try { RequireOwner(); ReleaseStartupStatus(); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    // Movie playback precedes catalog admission. It has a window and an
    // actual decode, but no menu, area, or fabricated scene to submit.
    private static int _moviesRetired;
    private static object MovieStats => new
    {
#if NWNANALOG_STANDALONE
        active = MovieService.StandaloneImage, pending = MovieService.StandalonePending,
        armed = MovieService.StandaloneArmed, onscreen = MovieService.OnScreen,
#else
        active = MovieFrame.StandaloneRows.Ok, onscreen = MovieService.OnScreen,
#endif
        drawn = MovieService.StandaloneDraws, retired = _moviesRetired,
        width = MovieFrame.StandaloneRows.Width, height = MovieFrame.StandaloneRows.Height,
        staged = MovieFrame.StandaloneRows.Ok
    };

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int MovieDraw(int width, int height, double delta, double scale, int w, int h,
                                int displayWidth, int displayHeight, byte* rgba, int bytes)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _resources != null || _area != null || GameGate.InModule || _startupStatus != null || rgba == null || bytes <= 0)
                throw new InvalidOperationException("Invalid startup movie admission.");
            var vk = _vk!;
            int status = BeginPanelFrame(vk, ref width, ref height, delta, scale, false, beforeCatalog: true);
            if (status != 0) return status;
            int before = MovieService.StandaloneDraws;
            MovieService.ShowStandalone(new ReadOnlySpan<byte>(rgba, bytes), w, h, displayWidth, displayHeight);
            int frames = PresentPanelFrame(vk, false, false, before);
            EndPanelFrame(vk, frames);
            return _window!.TryPlaceBelow(ref width, ref height, true) ? 0 : 3;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int MovieClose()
    {
        try
        {
            RequireOwner();
            if (MovieFrame.StandaloneRows.Ok) ++_moviesRetired;
            MovieService.ReleaseStandalone();
#if NWNANALOG_STANDALONE
            if (!MovieService.StandaloneArmed || MovieService.StandalonePending || MovieService.StandaloneImage)
                throw new InvalidOperationException("CX movie clip did not release its pending frame and image.");
#endif
            if (MovieService.OnScreen || MovieFrame.StandaloneRows.Ok)
                throw new InvalidOperationException("CX kept a withdrawn movie.");
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static LiveArea.PreMainPanel? _preMain;
    private static LiveArea.StartupSplash? _startupSplash;

    private static void ReleaseStartupSplash()
    {
        var splash = _startupSplash;
        _startupSplash = null;
        splash?.Dispose();
    }
#if !NWNANALOG_STANDALONE
    private static bool _preMainIcons;
#endif
    private static bool _preMainShown, _preKeysShown, _preVideoShown;
    private static int _preMainRetired;
    internal static bool IsPreMainSource(object source) =>
        (_preMain != null || _preBrowser != null || _preLoadingView > 0) && _area == null && ReferenceEquals(source, _resources);

    private static LiveArea.PreMainPanel RequirePreMain(int view)
    {
        RequirePregame(view);
        return _preMain ?? throw new InvalidOperationException("Stale pregame menu owner.");
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainOpenWithCatalogNames(int view, delegate* unmanaged<byte*, int, byte**, int> read,
        delegate* unmanaged<byte*, int, int> kind,
        delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
        delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file,
        delegate* unmanaged<int, nint, delegate* unmanaged<nint, byte*, int, int>, int> names, int role)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _startupStatus != null || MovieFrame.StandaloneRows.Ok || _preMain != null || _preBrowser != null || _resources != null || _area != null || _areaIcons != null ||
                GameGate.InModule || view <= Math.Max(_preMainRetired, Math.Max(_preBrowserRetired, _preNoticeRetired)) || !UiHostService.StandaloneActive || !GuiPass.Capturing)
                throw new InvalidOperationException("Invalid pregame menu admission.");
            if (role is not (>= 0 and <= 10 or 12 or 13 or 15 or 16 or 17 or 18 or 19 or 20 or 21 or 22 or 23 or 24 or 25 or 28 or 29 or 30 or 31 or 33 or 34 or LoadingRole)) throw new InvalidOperationException("Invalid pregame role.");
            _resources = new SessionCatalog(read, kind, locate, file, names);
            try
            {
                AttachCatalog(_resources);
#if NWNANALOG_STANDALONE
                // Startup and movie frames can hold failed texture requests from
                // before the first catalog. CX re-resolves live names on its next tick.
                TexRegistry.QueueResetAllLive();
#endif
                if (role == 0)
                {
#if !NWNANALOG_STANDALONE
                    // The earlier settings skin borrowed the player item catalog.
                    RadialIcons.BeginStandalone();
                    _preMainIcons = true;
#endif
                    AttachPreMainKeys();
                }
                if (role == LoadingRole) _preLoadingView = view;
                else if (role >= 2) _preBrowser = new LiveArea.BrowserPanel(_resources, view, role);
                else _preMain = new LiveArea.PreMainPanel(_resources, view, multiplayer: role == 1);
                return 0;
            }
            catch { ReleasePreMain(); throw; }
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainSelect(int view, int nextView, int options)
    {
        try
        {
            var previous = RequirePreMain(view);
            if (previous.Multiplayer || nextView <= view) throw new InvalidOperationException("Stale pregame page admission.");
            bool openOptions = InputBit(options);
            CloseConfig();
            // The session, catalog, gear and window input outlive a page.
            // Only the current page can submit a view or accept a hit.
            var next = new LiveArea.PreMainPanel(_resources!, nextView, openOptions);
            _preNoticeShown = _preBrowserShown = _preMainShown = _preKeysShown = _preVideoShown = false;
            _preMainRetired = previous.View;
            _preMain = next;
            previous.Dispose();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Menu and area loading both submit real GuiPass views on the active
    // presentation surface. Neither requires a world camera or actor.
    private static int BeginPanelFrame(VkBackend vk, ref int width, ref int height, double delta, double guiScale, bool main, bool beforeCatalog = false)
    {
        AttachSurface(vk, width, height);
        if (!_window!.TryPlaceBelow(ref width, ref height, false)) return 3;
        // The loader and movie have no catalog or panel pointer yet.
        if (beforeCatalog) FrameRegistry.Global.Run(FramePhase.Start);
        else if (!TexRegistry.TexturesReady()) return 2;
        EnsureTarget(width, height);
#if NWNANALOG_STANDALONE
        bool attached = vk.StandaloneWindow != 0 && vk.StandaloneWindow == _window.Handle;
#else
        bool attached = vk.HostWindowAttached;
#endif
        if (!GuiPass.Capturing || AlloyGate.Failed || vk.HostFrameHeld || !attached ||
            RenderSnapshot.Building.ViewCount != 0 || DbFeed.ViewCount != 0)
            throw new InvalidOperationException($"No CX panel frame. {GuiPass.Stats()} {AlloyGate.CapabilityReason} " +
                $"held={vk.HostFrameHeld} attached={attached} views={RenderSnapshot.Building.ViewCount}/{DbFeed.ViewCount}");
        WindowInputs.Publish((float)guiScale, (float)delta, atMainMenu: main);
        if (!beforeCatalog) RequestPointer();
        return 0;
    }

    private static int PresentPanelFrame(VkBackend vk, bool main, bool inModule, int? previousMovieDraws = null,
        MenuSettingsCheck.Sample? sample = null)
    {
        int frames = AlloyRenderer.FrameSeq;
        long presents = vk.Presents;
        if (FramePump.Presents != frames) throw new InvalidOperationException("Unfinished CX panel frame.");
#if NWNANALOG_STANDALONE
        long submits = vk.Submits;
#endif
        FrameRegistry.Global.Run(FramePhase.PrePresent);
        // GUI batches are held until present. CX's movie pass submits its
        // own list in DrawPending, which also drains the held GUI list.
        bool ready = previousMovieDraws is int previous
            ? MovieService.OnScreen && MovieService.StandaloneDraws == previous + 1
            : vk.HostFrameHeld;
        sample?.Append();
#if NWNANALOG_STANDALONE
        // During loading CX may already have queued the held panel ahead
        // of its immediate bake caption, as it does for a covered world.
        bool submittedLoading = !ready && previousMovieDraws == null && LoadingActive &&
            WindowInputs.HasWorldCommands(vk, submits);
        ready |= submittedLoading;
        // An initial or resizing frame can still be on CX's spare until Present.
        if (!ready || vk.ScreenNow.IsNull || GameGate.AtMainMenu != main || GameGate.InModule != inModule ||
#else
        if (!ready || !vk.AcquiredHostImage || GameGate.AtMainMenu != main || GameGate.InModule != inModule ||
#endif
            !ScreenOwner.Present(_window!.Handle) || AlloyGate.Failed || vk.Presents != presents + 1 || vk.Faults != 0)
            throw new InvalidOperationException($"Alloy panel present failed. ready={ready} held={vk.HostFrameHeld} " +
                $"loading={LoadingActive} menu={GameGate.AtMainMenu}/{main} module={GameGate.InModule}/{inModule} " +
                $"presents={vk.Presents - presents} faults={vk.Faults} {GuiPass.Stats()} {AlloyGate.CapabilityReason}");
#if NWNANALOG_STANDALONE
        if (submittedLoading && Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1")
            _file?.WriteLine($"CX loading panel presented after immediate submission. owner={_loadingOwner} epoch={_loadingEpoch} " +
                $"submits={vk.Submits - submits} presents={vk.Presents - presents} faults={vk.Faults}");
#endif
        return frames;
    }

    private static void EndPanelFrame(VkBackend vk, int frames)
    {
        FrameRegistry.Global.Run(FramePhase.PostPresent);
        if (vk.HostFrameHeld || FramePump.Presents != unchecked(frames + 1) || AlloyRenderer.FrameSeq != FramePump.Presents)
            throw new InvalidOperationException("CX panel present did not release its frame.");
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainDraw(int view, int width, int height, double delta, double guiScale, int visible, int keysView, int videoView, int covered, int browserView, int noticeView,
                                  int splashActive, double splashAlpha, byte* startupNotice)
    {
        try
        {
            RequirePregame(view);
            var menu = _preMain;
            var dialog = browserView == 0 ? null : RequireBrowser(browserView);
            var notice = noticeView == 0 ? null : RequireBrowser(noticeView);
            if (notice != _preNotice) throw new InvalidOperationException("Invalid browser notice presentation.");
            bool show = InputBit(visible);
            bool blocked = InputBit(covered);
            if (dialog != _preBrowser || menu == null && (dialog == null || show) ||
                dialog != null && menu != null && (!menu.Multiplayer || !show || !blocked))
                throw new InvalidOperationException("Invalid browser dialog presentation.");
            if (blocked)
            {
                menu?.CutHint();
                _preMainShown = false;
            }
            if (keysView < 0 || videoView < 0 || (keysView > 0 && videoView > 0) ||
                ((keysView > 0 || videoView > 0) && (show || menu?.Options != true)))
                throw new InvalidOperationException("Invalid pregame Options child presentation.");
            var vk = _vk!;
            bool splash = InputBit(splashActive);
            if (_config != null && (_config.PreMainView != view || menu == null || menu.Multiplayer ||
                menu.Options == _config.Window.ClientTools ||
                show || keysView != 0 || videoView != 0 || splash))
                throw new InvalidOperationException("Invalid pregame Game Options presentation.");
            if (splash)
            {
                if (menu is not { Multiplayer: false } || dialog != null || notice != null || _loginPanel != null ||
                    keysView != 0 || videoView != 0 || !double.IsFinite(splashAlpha) || splashAlpha is < 0 or > 1)
                    throw new InvalidOperationException("Invalid startup splash admission.");
                _startupSplash ??= new LiveArea.StartupSplash(_resources!);
            }
            else ReleaseStartupSplash();
            // The startup splash owns no main menu or gear. During fade-out
            // the admitted menu shares the same catalog underneath it.
            bool main = menu is { Multiplayer: false } && (!splash || show || menu.Options);
            int status = BeginPanelFrame(vk, ref width, ref height, delta, guiScale, main);
            if (status == 2) return status;
            _preNoticeShown = _preBrowserShown = _preMainShown = _preKeysShown = _preVideoShown = false;
            if (status != 0) return status;
            if (menu != null) menu.StartupNotice = show && !blocked && !splash && !menu.Multiplayer
                ? Text(startupNotice) : "";
            if (show) menu!.RequestView();
            else if (keysView > 0) menu!.RequestKeys(keysView);
            else if (videoView > 0) menu!.RequestVideo(videoView);
            dialog?.RequestView();
            dialog?.QueueProgress(width, height);
            notice?.RequestView();
            bool profiles = RequestLoginView(null);
            _config?.Queue(width, height, blocked || profiles);
            QueueMenuDebug(width, height, !splash && !blocked && !profiles && notice == null && (show || dialog != null));
            _startupSplash?.RequestView((float)splashAlpha);
            using var sample = main && menu?.Options == true && !blocked && !profiles && (show || keysView > 0)
                ? _menuSettingsCheck?.Next(vk, keysView > 0) : null;
            int frames = PresentPanelFrame(vk, main, false, sample: sample);
            // DbGui.LastIssued belongs to the last submitted view.
            try
            {
                if (show) menu!.Presented(dialog != null || profiles || splash);
                else if (keysView > 0) menu!.KeysPresented();
                else if (videoView > 0) menu!.Video.VideoPresented(true);
                dialog?.Presented(notice != null || profiles);
                notice?.Presented(profiles);
                _loginPanel?.Presented();
                _startupSplash?.Presented();
            }
            finally { EndPanelFrame(vk, frames); }
            sample?.Read();
            if (show) menu!.VerifyFirstPresent(_file!);
            TexRegistry.CheckCatalogAccess();
            if (!_window!.TryPlaceBelow(ref width, ref height, true)) return 3;
            _loginShown = profiles;
            _preBrowserShown = dialog != null && notice == null && !profiles;
            _preNoticeShown = notice != null;
            _preMainShown = show && !blocked && !profiles;
            _preKeysShown = keysView > 0;
            _preVideoShown = videoView > 0;
            return _startupSplash is { Ready: false } ? 4 : 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainRef(int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = RequirePreMain(view).LabelRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainLabel(int view, int slot, byte* text)
    {
        try { RequirePreMain(view).Label(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainPlace(int view, int x, int y, int pressed, int hover, int enabledMask)
    {
        try { RequirePreMain(view).Place(x, y, pressed, hover, enabledMask); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainBounds(int view, int slot, float* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            RequirePreMain(view).Bounds(slot).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainPick(int view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var menu = RequirePreMain(view);
            *result = _preMainShown && _window?.Aligned == true ? menu.Pick(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainPointer(int view, int x, int y, int button, int pressed, int clicks, int wheel, int gui,
                                     int slot, byte* unavailable, int* flags)
    {
        try
        {
            var menu = RequirePreMain(view);
            if (flags == null) throw new ArgumentNullException(nameof(flags));
            // The owner can move between the pick and the pointer callback.
            // Consume the event without routing it into the departing image.
            if (_window?.Aligned != true)
            {
                CancelPreMainInput();
                *flags = 1;
                return 0;
            }
            if (GameGate.AtMainMenu == menu.Multiplayer)
                throw new InvalidOperationException("Missing active main-menu surface.");
            int status = MenuPointer(x, y, button, pressed, clicks, wheel, gui, flags);
            if (KnobPanelService.StandaloneWindow?.WantsKeyboard == true) *flags |= 4;
            if (button != 0 || wheel != 0 || (*flags & 1) != 0 || (!_preMainShown && !_preKeysShown))
                menu.CutHint();
            else menu.PointHint(slot, x, y, Text(unavailable));
            return status;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void CancelPreMainInput()
    {
        // The menu has exclusive use of UiHost outside a module. A right
        // or middle press can be captured here just like a left press.
        _preMain?.CutHint();
        UiHost.ClearPointerGrabs();
        if (KnobPanelService.StandalonePanel is not { } panel) return;
        panel.MouseUp();
        if (panel.WaitingAny) panel.DeclineKey();
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainPressLost(int view)
    {
        try
        {
            RequirePregame(view);
            CancelPreMainInput();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreMainClose(int view)
    {
        try
        {
            if (view > 0 && view == _preLoadingView) RequireLoadingSource(view);
            else RequirePregame(view);
            // Retire all input and catalog ownership now. The last presented
            // image belongs to the window, independently of the next page.
            ReleasePreMain(keepSurface: true);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PanelSurface(int generation, int keep)
    {
        try
        {
            RequireOwner();
            // A panel-only present can bridge the switch to a live area.
            // A world presentation supersedes it, even with loading UI on top.
            bool panel = generation == -1 ? _area == null :
                _area != null && _area.Generation == generation && !_area.CameraPresented;
            if (_ui == 0 || !panel || MovieFrame.StandaloneRows.Ok)
                throw new InvalidOperationException("Stale panel surface.");
            bool retain = InputBit(keep);
            // Never reveal or move a hidden window here. Only a new CX
            // present can show it again after placement was lost.
            if (retain && _window?.Aligned == true) return 0;
            _window?.Hide();
            return retain ? 3 : 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void ClosePreMainControls()
    {
        try
        {
            try { CloseConfig(); }
            finally { CancelPreMainInput(); }
        }
        finally
        {
            try { KnobPanelService.Close(); }
            finally { KnobPanelService.StandalonePanel?.ReleaseStandaloneArt(); }
        }
    }

    private static void ReleasePreMain(bool keepSurface = false)
    {
        SuspendDebug();
        if (!keepSurface) _window?.Hide();
        _preNoticeShown = _preBrowserShown = _preMainShown = _preKeysShown = _preVideoShown = false;
        var menu = _preMain;
        _preMain = null;
        if (_preLoadingView > 0)
        {
            _preMainRetired = _preLoadingView;
            _preLoadingView = 0;
        }
        else if (menu != null || _preBrowser != null) _preMainRetired = menu?.View ?? _preBrowser!.View;
        try
        {
            try
            {
                try { ClosePreMainControls(); }
                finally
                {
#if NWNANALOG_STANDALONE
                    WindowInputs.ReleaseSession();
#else
                    UiHostService.SetStandaloneState(false, false, false, 1f, false, atMainMenu: false);
#endif
                }
            }
            finally
            {
                try { ReleasePreMainKeys(); }
                finally
                {
#if !NWNANALOG_STANDALONE
                    try
                    {
#endif
                        try
                        {
                            try { ReleaseLoading(); }
                            finally
                            {
                                try { DropLogin(); }
                                finally { DropBrowser(); }
                            }
                        }
                        finally
                        {
                            try { ReleaseStartupSplash(); }
                            finally { menu?.Dispose(); }
                        }
#if !NWNANALOG_STANDALONE
                    }
                    finally
                    {
                        if (_preMainIcons) RadialIcons.EndStandalone();
                        _preMainIcons = false;
                    }
#endif
                }
            }
        }
        finally
        {
            try
            {
                ReleasePointer();
                TextAtlas.ContentEdge();
                // CX's own periodic report can acquire solid_noise even
                // without a world. Retire that lease before the catalog.
                FrameSnapshot.ReleaseStandaloneNoise();
                DbFeed.ModuleEdge(_log);
                DbFeed.FoldFrame();
            }
            finally { DropCatalog(); }
        }
#if NWNANALOG_STANDALONE
        // Check the actual owners after release. Page-scoped receipts are already gone.
        if (_preMainKeys != null || KnobPanelService.StandalonePanel?.WindowInput != null ||
            KnobPanelService.IsOpen || UiHost.HasPointerGrab)
            throw new InvalidOperationException("CX retained pregame input after the menu closed.");
#endif
    }
}
