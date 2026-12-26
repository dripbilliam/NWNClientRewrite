using System.Text;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// The same settings window can own input in a world or at the main menu.
// Keep the actual window callbacks bound only to the admitting owner.
internal sealed unsafe class SettingsKeySource
{
    private readonly long _owner;
    private readonly delegate* unmanaged<long, byte*, int> _windowKey;
    private readonly delegate* unmanaged<long, int, byte*, int, int> _windowName;

    internal SettingsKeySource(long owner, delegate* unmanaged<long, byte*, int> windowKey,
        delegate* unmanaged<long, int, byte*, int, int> windowName)
    {
        _owner = owner;
        _windowKey = windowKey;
        _windowName = windowName;
    }

    internal KnobPanel.WindowKeys Bind(ITextInputKeys field, uint escape, uint enter, uint keypadEnter,
#if NWNANALOG_STANDALONE
        delegate* unmanaged<long, int, int> down, Func<bool> focused,
#endif
        ReadOnlySpan<uint> keys, Func<int> modifiers)
        => new(field, escape, enter, keypadEnter, keys[0], keys[1], modifiers,
#if NWNANALOG_STANDALONE
            focused, Poll(down),
#endif
            new(keys[2], keys[3], keys[4], keys[5], Code, Name));

#if NWNANALOG_STANDALONE
    private Func<int, bool> Poll(delegate* unmanaged<long, int, int> down)
    {
        if (down == null) throw new ArgumentException("No settings key poll.", nameof(down));
        return code => down(_owner, code) == 1;
    }
#endif

    internal static bool Dispatch(int key, byte* text, int modifiers)
    {
        // A window event carries both a key and its optional text. Text belongs
        // to the field active when the event arrived, including for shortcuts
        // that cause CX to open a new editor.
        bool editing = KnobPanelService.StandalonePanel?.Editing == true;
        bool used = key != 0 && UiHost.DispatchKey(checked((uint)key), modifiers);
        if (editing && KnobPanelService.StandaloneWindow?.WantsKeyboard == true && text != null && *text != 0)
            used |= UiHost.DispatchText((nint)text);
        return used;
    }

    internal int Code(string name)
    {
        fixed (byte* text = Encoding.UTF8.GetBytes(name + "\0"))
        {
            int key = _windowKey(_owner, text);
            return key >= 0 ? key : throw new InvalidOperationException("Lost the current window key input.");
        }
    }

    private string Name(int key)
    {
        const int capacity = 128;
        byte* text = stackalloc byte[capacity];
        int size = _windowName(_owner, key, text, capacity);
        if (size == 0) return "";
        if (size < 0 || size > capacity || text[size - 1] != 0)
            throw new InvalidOperationException("Invalid or stale window key name.");
        return Encoding.UTF8.GetString(text, size - 1);
    }
}