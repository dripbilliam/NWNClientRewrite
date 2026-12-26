#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;
using CX.Services.Radial;

namespace CX.Services.Nui;

// The executable has no standalone image owner. The session can start before
// an area exists. Resolve the current disclosed identity at the point of use.
internal static unsafe partial class NuiItemIcons
{
    internal record IconSource(IconKind Kind, int Width, int Height, string[] Names, int[] Rows);

    internal readonly record struct LookRow(bool Known, string DefaultIcon, int EffectRows, int CloakRows,
        int ModelType, string ItemClass, uint EquipSlots);

    // A model validated by the same catalog path as an individual item image.
    // Only a disclosed item has an owner. An @look has no object number.
    internal sealed record WearModel(int BaseItem, uint EquipSlots, ushort[] Models, byte[] Colors,
        string[] Names, IKnownItem? Owner);
    // The inventory owns this identity until withdrawal or an appearance change.
    internal interface IKnownItem
    {
        int BaseItem { get; }
        byte Gender { get; }
        ushort[] Models { get; }
        byte[] Colors { get; }
    }

    internal interface ILookInput
    {
        IKnownItem? Item(uint clientId);
        LookRow Row(int baseItem);
        NuiModelView.IViewport? OpenItem(int baseItem, ReadOnlySpan<ushort> models, ReadOnlySpan<byte> colors,
            ReadOnlySpan<string> names, int width, int height);
        IconSource? Make(int baseItem, byte gender, byte effect, ReadOnlySpan<ushort> models,
                         ReadOnlySpan<byte> colors, ReadOnlySpan<byte> partColors);
    }

    internal static IKnownItem? Known(nint context, uint clientId)
    {
        if (context == 0 || context != _owner || !NuiFlush.OwnsStandalone(context) ||
            clientId == NuiModelDoll.InvalidId || _looks == null || _disclosed?.Invoke(clientId) != true) return null;
        return _looks().Item(clientId);
    }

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
        _log = log;
        _disclosed = disclosed;
        _looks = looks;
        _owner = context;
        // No itemicon or lookicon announcement until the corresponding
        // native image path is installed and can serve that request.
    }

    internal static void StopStandalone(nint context)
    {
        if (_owner == 0 || _owner != context || _ref != null || NuiFlush.OwnsStandalone(context))
            throw new InvalidOperationException("Stale or busy NUI item image owner.");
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