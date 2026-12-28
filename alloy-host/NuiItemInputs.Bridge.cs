#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;

namespace CX.Services.Nui;

// The executable has no standalone image owner. The session can start before
// an area exists. Resolve the current disclosed identity at the point of use.
internal static unsafe partial class NuiItemIcons
{
    internal static IKnownItem? Known(nint context, uint clientId)
    {
        if (context == 0 || context != _owner || !NuiFlush.OwnsStandalone(context) ||
            clientId == NuiModelDoll.InvalidId || _looks == null || _disclosed?.Invoke(clientId) != true) return null;
        return _looks().Item(clientId);
    }

    private static bool _imagesRegistered;
    internal static bool ModelInputsBound => ItemsBound() && _looks != null;
    private static bool ItemsBound() => _disclosed != null && NuiFlush.OwnsStandalone(_owner) && NuiFlush.StandaloneLive;

    private static nint _owner;
    private static Func<uint, bool>? _disclosed;
    private static Func<ILookInput>? _looks;

    internal static void StartStandalone(nint context, ExtenderLog log, Func<uint, bool> disclosed,
        Func<ILookInput>? looks)
    {
        ArgumentNullException.ThrowIfNull(disclosed);
        ArgumentNullException.ThrowIfNull(log);
        if (context == 0 || _owner != 0 || _ready || _ref != null)
            throw new InvalidOperationException("NUI item image owner already active or invalid.");
        _enabled = NuiKnobs.Enabled;
        _on = NuiKnobs.ItemIcons;
        if (!_imagesRegistered)
        {
            RegisterCapabilities(ItemsBound, static () => _looks != null);
            _imagesRegistered = true;
        }
        // The recorder owns the shared Enabled notification and announces
        // only after this context has also bound its policy service.
        _on.Changed += Capabilities.Refresh;
        _log = log;
        _disclosed = disclosed;
        _looks = looks;
        _owner = context;
    }

    internal static void StopStandalone(nint context)
    {
        if (_owner == 0 || _owner != context || _ref != null || _windowImages != 0 || NuiFlush.OwnsStandalone(context))
            throw new InvalidOperationException("Stale or busy NUI item image owner.");
        _on!.Changed -= Capabilities.Refresh;
        _owner = 0;
        _disclosed = null;
        _looks = null;
        _log = null;
        _logged = _b64Len = _w = _h = 0;
        _tga = _b64 = null;
        _canvas = _layer = null;
    }
}
#endif