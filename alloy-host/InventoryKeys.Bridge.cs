#if NWNANALOG_STANDALONE
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Inventory;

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
    // CX's window factory binds the view, but the stock callbacks only
    // synchronize the player. Keep those callbacks and publish the window
    // that actually gained or lost search focus to the same service.
    private static void BindSearchFocus(InventoryWindow view, Window surface)
    {
        var button = surface.OnMouseButton!;
        surface.OnMouseButton = (down, code, x, y) =>
        {
            bool consumed = button(down, code, x, y);
            if (view.AssociateView) SyncKeyboard(view, surface);
            if (down && consumed && _associate is { } other)
            {
                var previous = view.AssociateView ? _window : other.Surface;
                if (previous?.WantsKeyboard == true) previous.OnFocusLost?.Invoke();
            }
            return consumed;
        };
        // A policy or layout change can remove search between key events.
        surface.DrawContent += () => SyncKeyboard(view, surface);
        if (!view.AssociateView) return;
        var key = surface.OnKey!;
        surface.OnKey = (code, mods) =>
        {
            bool consumed = key(code, mods);
            SyncKeyboard(view, surface);
            return consumed;
        };
        surface.OnFocusLost += () => SyncKeyboard(view, surface);
    }

    private static bool CanReceiveKeys => !InventorySuspended && PanelInput is { Modal: false };
    private static bool SearchOwner(Window? owner) =>
        owner != null && (owner == _window || owner == _associate?.Surface);

    internal static bool StandaloneSearchFocused => CanReceiveKeys &&
        (_window!.WantsKeyboard || _associate?.Surface.WantsKeyboard == true) &&
        SearchOwner(UiHost.InventoryKeyboardOwner());
    internal static bool StandaloneKeyboard => StandaloneSearchFocused || (CanReceiveKeys && _goldState.Win!.SuppressChords);

    internal static bool StandaloneKey(uint key, bool shift, bool ctrl, bool alt, byte* text)
    {
        if (!CanReceiveKeys || (!_inv.Open && !(AssociatePresented && _associate!.View.Open) &&
            !_goldState.Win!.SuppressChords)) return false;
        var editor = UiHost.InventoryKeyboardOwner();
        if (editor != null && !SearchOwner(editor)) return false;
        bool used = key != 0 && UiHost.DispatchKey(key, WindowFieldKeys.Modifiers(shift, ctrl, alt));
        // A key may enter or leave search. Only a continuing edit receives
        // the same event's committed UTF-8 text, synchronously on this thread.
        if (editor != null && !ctrl && !alt && text != null && *text != 0 &&
            editor == UiHost.InventoryKeyboardOwner())
            used |= UiHost.DispatchText((nint)text);
        return used;
    }
}
#endif