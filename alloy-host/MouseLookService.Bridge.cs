#if NWNANALOG_STANDALONE
using CX.Framework;
using CX.Ui;

namespace CX.Services.Camera;

public sealed unsafe partial class MouseLookService
{
    private static KeyNames.WindowKeys? _mouseKeys;
    private static CX.Ui.Window? _crosshair;
    internal static IChordConsumer StandaloneToggle { get; } = new ActionToggle();

    internal static void StartStandalone(ExtenderLog log, KeyNames.WindowKeys keys)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(keys);
        if (keys.Alt is 0 or > int.MaxValue)
            throw new ArgumentException("CX MouseLook requires the window Alt key.");
        if (_mouseKeys != null || S.Log != null || _crosshair != null && UiHost.Windows.Contains(_crosshair))
            throw new InvalidOperationException("CX MouseLook is already attached.");

        _mouseKeys = keys;
        S.Log = log;
        try
        {
            CameraKnobs.Declare();
            CameraBridge.Configure();
            CursorKeysChanged();

            // CX creates one permanent crosshair. Retire only its registration
            // between player lifetimes and reattach that exact window.
            if (_crosshair == null)
            {
                int before = UiHost.Windows.Count;
                Crosshair.Register();
                if (UiHost.Windows.Count != before + 1)
                    throw new InvalidOperationException("CX did not register the crosshair.");
                _crosshair = UiHost.Windows[before];
            }
            else UiHost.Register(_crosshair);

            ActionKeyChanged();
            UiHost.AddChordConsumer(StandaloneToggle);
        }
        catch
        {
            StopStandalone(keys);
            throw;
        }
    }

    internal static void StopStandalone(KeyNames.WindowKeys keys)
    {
        if (_mouseKeys == null) return;
        if (!ReferenceEquals(_mouseKeys, keys))
            throw new InvalidOperationException("Stale CX MouseLook owner.");
        UiHost.RemoveChordConsumer(StandaloneToggle);
        if (_crosshair != null) UiHost.Unregister(_crosshair);
        _mouseKeys = null;
        S.Log = null;
        CursorKeysChanged();
        ActionKeyChanged();
    }
}
#endif