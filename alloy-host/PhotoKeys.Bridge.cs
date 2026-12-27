#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Services.Camera;

// The player owns the same key reader for Interact, MouseLook and Photo Mode.
// PhotoModeService still resolves its own settings, including later rebinds.
internal static class PhotoKeys
{
    private static KeyNames.WindowKeys? _owner;
    internal static int Code(string name) => _owner?.Code(name) ?? 0;

    internal static void Bind(KeyNames.WindowKeys owner)
    {
        if (_owner != null) throw new InvalidOperationException("Photo Mode already has a keyboard.");
        ArgumentNullException.ThrowIfNull(owner);
        _owner = owner;
        try
        {
            PhotoModeService.ToggleKeyChanged();
            PhotoModeService.FlightKeysChanged();
            PhotoModeService.PanelKeyChanged();
            PhotoModeService.PlayKeyChanged();
            PhotoModeService.PointKeyChanged();
            PhotoModeService.ReplaceKeyChanged();
        }
        catch
        {
            Release(owner);
            throw;
        }
    }

    internal static void Release(KeyNames.WindowKeys owner)
    {
        if (_owner == null) return;
        Require(owner);
        _owner = null;
        RustHost.FreeCamSetToggleKey(0);
        RustHost.FreeCamSetFlightKeys(0, 0, 0, 0);
        RustHost.PhotoSetPanelKey(0);
        RustHost.cxrs_free_cam_set_play_key(0);
        RustHost.cxrs_free_cam_set_point_key(0);
        RustHost.cxrs_free_cam_set_replace_key(0);
    }

    internal static void Require(KeyNames.WindowKeys owner)
    {
        if (_owner == null || !ReferenceEquals(_owner, owner))
            throw new InvalidOperationException("Stale Photo Mode keyboard.");
    }
}
#endif