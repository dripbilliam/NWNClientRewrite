using CX.Ui;

namespace CX.Ui
{
    public static partial class UiHost
    {
        // TakePointerGrab would also withdraw the press from a different window.
        internal static bool OwnsLoadingRelease(Window owner, int button) =>
            HasPointerGrab && ReferenceEquals(_grab.Snapshot()[button], owner);
    }
}

namespace CX.Alloy
{
    internal static unsafe partial class LightmapBake
    {
#if NWNANALOG_STANDALONE
        // A missing panel and a panel that has finished waiting are distinct
        // inputs to EngineArtUp. CX owns the transition between the two.
        private static bool? StandalonePanelWait() =>
            NWNAnalog.AlloyHost.LoadingBarBinding.PanelWait();
#endif

        // InstallHold registers this window even when a silent hold has no cover.
        // A matching release can arrive after both the hold and the panel ended.
        internal static bool LoadingInputOwner(int button, bool down) =>
            _surface != null && (down ? _surface.SuppressChords :
                button is >= 1 and <= 5 && UiHost.OwnsLoadingRelease(_surface, button));

        internal static bool LoadingKey(uint key, int mods, in UiInputService.EscUnder under) =>
            LoadingInputOwner(0, true) && UiInputService.PumpKeyDown(key, mods, under);

        internal static bool LoadingButton(byte button, bool down, int x, int y, in UiInputService.PointerUnder under)
        {
            if (!LoadingInputOwner(button, down)) return false;
            var outcome = down ? UiInputService.RoutePress(button, x, y, under)
                               : UiInputService.RouteRelease(button, x, y, under);
            return outcome == UiInputService.PointerOutcome.Taken;
        }
    }
}
