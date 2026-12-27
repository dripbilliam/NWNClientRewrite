#if NWNANALOG_STANDALONE
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Inventory;

internal sealed partial class InventoryInput
{
    internal bool Modal;
}

internal sealed partial class InventoryWindow
{
    // Unattached CX self-check windows use their original keys. Player
    // admission always replaces all six before registration with UiHost.
    private (uint Escape, uint Return, uint Backspace, uint PageUp, uint PageDown, uint F) WindowKeys
        = (KeyEscape, KeyReturn, KeyBackspace, KeyPageUp, KeyPageDown, KeyF);

    internal void BindWindowKeys(ReadOnlySpan<int> codes)
    {
        // cx_inventory.gd supplies the inventory and quantity keys together.
        if (codes.Length != 22) throw new InvalidDataException("Missing inventory bindings.");
        for (int i = 0; i < codes.Length; ++i)
            if (codes[i] <= 0 || codes[..i].Contains(codes[i]))
                throw new InvalidDataException("Invalid or repeated inventory key.");
        WindowKeys = ((uint)codes[0], (uint)codes[1], (uint)codes[2],
                      (uint)codes[3], (uint)codes[4], (uint)codes[5]);
    }
}

public sealed unsafe partial class InventoryService
{
    private static bool CanReceiveKeys => _viewAttached && StandaloneInput is { Modal: false };
    internal static bool StandaloneSearchFocused => CanReceiveKeys && _window!.WantsKeyboard;
    internal static bool StandaloneKeyboard => StandaloneSearchFocused || (CanReceiveKeys && _goldState.Win!.SuppressChords);

    internal static bool StandaloneKey(uint key, bool shift, bool ctrl, bool alt, byte* text)
    {
        if (!CanReceiveKeys || (!_inv.Open && !StandaloneKeyboard)) return false;
        bool editing = StandaloneSearchFocused;
        if (!editing && UiHost.AnyKeyboardOwner) return false;
        bool used = key != 0 && UiHost.DispatchKey(key, WindowFieldKeys.Modifiers(shift, ctrl, alt));
        // A key may enter or leave search. Only a continuing edit receives
        // the same event's committed UTF-8 text, synchronously on this thread.
        if (editing && StandaloneSearchFocused && !ctrl && !alt && text != null && *text != 0)
            used |= UiHost.DispatchText((nint)text);
        return used;
    }
}
#endif