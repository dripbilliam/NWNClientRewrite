using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Quickbar;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private const int LoadingRole = 35;
    private static int _preLoadingView;
    private static LiveArea.LoadingPanel? _loading;
    private static int _loadingOwner, _loadingEpoch = -1, _loadingRetired, _loadingLastOwner, _loadingLastEpoch = -1;
    private static long _loadingOnly, _loadingAtAreaStart;
    private static bool _loadingShown, _loadingCompact;
    internal static bool LoadingActive => _loading != null;

    // A lobby announcement can precede the area snapshot. Each side of the
    // catalog handover owns its own panel on the same device and window.
    private static SessionCatalog RequireLoadingSource(int owner)
    {
        RequireOwner();
        if (_resources == null || !ReferenceEquals(_resources, TexRegistry.SessionSource) ||
            _ui == 0 || !GuiPass.Capturing || _preMain != null || _preBrowser != null ||
            (owner > 0
                ? _preLoadingView != owner || _area != null || GameGate.InModule
                : _preLoadingView != 0 || _area == null || !GameGate.InModule || owner != -1L - _area.Generation))
            throw new InvalidOperationException("Stale loading catalog owner.");
        return _resources;
    }

    private static LiveArea.LoadingPanel RequireLoading(int owner, int epoch)
    {
        RequireLoadingSource(owner);
        if (_loading == null || _loadingOwner != owner || _loadingEpoch != epoch)
            throw new InvalidOperationException("Stale loading panel.");
        return _loading;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingUpdate(int owner, int epoch, byte* art, byte* title, byte* description, byte* tip,
                                    double percent, int compact, int hover, int pressed)
    {
        try
        {
            var source = RequireLoadingSource(owner);
            if (epoch != -2 && (epoch < 0 || owner < 0 && epoch != _area!.Generation) ||
                !double.IsFinite(percent) || percent is < 0 or > 100 ||
                _loading != null && (_loadingOwner != owner || _loadingEpoch != epoch))
                throw new InvalidOperationException("Invalid loading panel update.");
            bool small = InputBit(compact), over = InputBit(hover), down = InputBit(pressed);
            if (_loading == null)
            {
                FrameDrops?.Reset();
                _levelShown = false;
                SuspendDebug();
                _nui?.Suspend();
            }
            var panel = _loading ?? new LiveArea.LoadingPanel(source);
            try { panel.Update(Text(art), Text(title), Text(description), Text(tip), (float)percent, small, over, down); }
            catch
            {
                _loadingShown = false;
                if (_loading == null) panel.Dispose();
                throw;
            }
            if (_loadingCompact != small) _loadingShown = false;
            _loading = panel;
            _loadingCompact = small;
            _loadingOwner = owner;
            _loadingEpoch = epoch;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Only when the session has no world view this tick. The normal world
    // submission instead requests the same panel in that world's GUI pass.
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingDraw(int owner, int epoch, int width, int height, double delta, double guiScale)
    {
        try
        {
            var panel = RequireLoading(owner, epoch);
            var vk = _vk!;
            int status = BeginPanelFrame(vk, ref width, ref height, delta, guiScale, false);
            if (status != 0)
            {
                if (status == 3) _loadingShown = false;
                return status;
            }
            _loadingShown = false;
            panel.RequestView();
            int frames = PresentPanelFrame(vk, false, owner < 0);
            ++_loadingOnly;
            if (_area != null) _area.CameraPresented = false;
            try { panel.Presented(); }
            finally { EndPanelFrame(vk, frames); }
            TexRegistry.CheckCatalogAccess();
            if (!_window!.TryPlaceBelow(ref width, ref height, true)) return 3;
            _loadingShown = true;
            return panel.ArtReady ? 0 : 4;
        }
        catch (Exception error) { return Fail(error); }
    }

    internal static void RequestLoadingView()
    {
        if (_area == null || _loading == null || _loadingOwner != -1L - _area.Generation ||
            _loadingEpoch != -2 && _loadingEpoch != _area.Generation)
            throw new InvalidOperationException("Missing loading panel for the world view.");
        _loadingShown = false;
        RequestPointer();
        _loading.RequestView();
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingPick(int owner, int epoch, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            *hit = 0;
            if (owner == 0 && _loading == null) { RequireOwner(); return 0; }
            var panel = RequireLoading(owner, epoch);
            if (_loadingShown && _window?.Aligned == true && panel.Hit(x, y)) *hit = 1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingArtReady(int owner, int epoch, int* ready)
    {
        try
        {
            if (ready == null) throw new ArgumentNullException(nameof(ready));
            *ready = 0;
            var panel = RequireLoading(owner, epoch);
            if (_loadingShown && _window?.Aligned == true && panel.ArtReady) *ready = 1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // The cover is a local input owner. Never gate the area acknowledgement
    // or take a release away from another CX window.
    private static bool OwnsCoverEvent(int generation, int button, bool down)
    {
        RequireOwner();
        if (button is < 0 or > 5 || (!down && button == 0))
            throw new ArgumentOutOfRangeException(nameof(button));
        return (!down || _area != null && _area.Generation == generation) &&
            LightmapBake.LoadingInputOwner(button, down);
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingCoverOwner(int generation, int button, int down, int* owner)
    {
        try
        {
            if (owner == null) throw new ArgumentNullException(nameof(owner));
            *owner = OwnsCoverEvent(generation, button, InputBit(down)) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingCoverKey(int generation, int key, int modifiers, int modal, int cutscene, int typing,
                                      int targeting, int* consumed)
    {
        try
        {
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = 0;
            if (!OwnsCoverEvent(generation, 0, true)) return 0;
            var under = new UiInputService.EscUnder(InputBit(modal), InputBit(cutscene),
                _nui?.Owner.Live.Context ?? 0, _nui?.Editing == true, InputBit(typing)
#if NWNANALOG_STANDALONE
                , InputBit(targeting)
#endif
            );
            int mods = QuickbarService.StandaloneModifiers((modifiers & 1) != 0, (modifiers & 2) != 0, (modifiers & 4) != 0);
            *consumed = LightmapBake.LoadingKey(checked((uint)key), mods, under) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingCoverButton(int generation, int button, int down, int x, int y, int stockGui, int* consumed)
    {
        try
        {
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = 0;
            bool press = InputBit(down);
            if (button == 0 || !OwnsCoverEvent(generation, button, press)) return 0;
            bool gui = _loading == null ? InputBit(stockGui) :
                _loadingShown && _window?.Aligned == true && _loading.Hit(x, y);
            var under = new UiInputService.PointerUnder(NuiCovers(x, y), gui, UiMenuInput.MenuWindowAt(x, y));
            *consumed = LightmapBake.LoadingButton(checked((byte)button), press, x, y, under) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void ReleaseLoading()
    {
        var panel = _loading;
        if (panel == null) return;
        _loading = null;
        _loadingShown = _loadingCompact = false;
        _loadingLastOwner = _loadingOwner;
        _loadingLastEpoch = _loadingEpoch;
        _loadingOwner = 0;
        _loadingEpoch = -1;
        panel.Dispose();
        ++_loadingRetired;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LoadingClose(int owner, int epoch)
    {
        try { RequireLoading(owner, epoch); ReleaseLoading(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}
