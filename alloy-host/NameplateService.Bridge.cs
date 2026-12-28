#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Chat;
using CX.Ui;

namespace CX.Services.Nameplate;

public sealed unsafe partial class NameplateService
{
    internal static PlateInput? StandaloneInput { get; private set; }
    internal static ChatPortraits? PlateArt { get; private set; }

    private static void RequirePortraitSource()
    {
        if (PlateArt == null || TextRig.RecordingPortrait != PlateArt)
            throw new InvalidOperationException("No active nameplate portrait catalog.");
    }
    internal static bool StandaloneActive => StandaloneInput != null && _plates != null;

    // Initialize owns process-wide policy. Each area lends its UI, catalog and
    // camera only until that area or its chat connection is withdrawn.
    internal static void InstallStandalone(ExtenderLog log, PlateInput input)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(input);
        if (StandaloneInput != null || _plates != null)
            throw new InvalidOperationException("An area already owns nameplates.");
        if (!GameGate.InModule || !UiHostService.StandaloneActive || !ChatService.StandaloneAreaActive ||
            TexRegistry.TextureFiles is not { } catalog || !SceneDb.Cameras.Valid(input.Camera) ||
            !SceneDb.Scenes.Valid(SceneDb.CamScene[input.Camera.Index]))
            throw new InvalidOperationException("Missing nameplate area, camera or UI.");

        StandaloneInput = input;
        _log = log;
        try
        {
            _chrome.Skin.Raw.BindCatalog(catalog);
            RegisterWindow();
            BindPlateButton(_plates!, input);
            PlateArt = new ChatPortraits(_plates!);
            // The first notes can arrive before the first Draw. ApplyMaster
            // clears the table on an edge, so take the initial edge here.
            ApplyMaster(NameplateKnobs.Enabled.V);
            Capabilities.Refresh();
        }
        catch { ReleaseStandalone(); throw; }
    }

    internal static void ReleaseStandalone()
    {
        if (StandaloneInput is not { } input) return;
        StandaloneInput = null;
        try
        {
            if (_plates != null) UiHost.Unregister(_plates);
            PlateArt?.Dispose();
            PlateArt = null;
            if (_plates != null)
            {
                _plates.DrawContent = null;
                _plates.OnMouseButton = null;
            }
            _recording = null;
            _standaloneClicks = 0;
            _plates = null;
            NameplateKnobs.G.Status = null;
            ApplyMaster(false);
            _plateGrab = _probe = _animPrimed = _wasInModule = false;
            _animClockMs = 0;
            Array.Clear(_hitCount);
            foreach (var buffer in _hits) Array.Clear(buffer);
            Array.Clear(_portraitRef);
            _spans.N = 0;
        }
        finally
        {
            BandWords.ReleaseSource(input);
            _log = null;
            try { _chrome.Skin.Raw.ReleaseStandalone(); }
            finally { Capabilities.Refresh(); }
        }
    }
}
#endif
