#if NWNANALOG_STANDALONE
namespace CX.Services.Quickbar;

internal static unsafe partial class QuickbarNative
{
    private static string StandaloneTipText(int b) =>
        QuickbarService.StandaloneInput is { } view && view.HasButton(b)
            ? view.TipText(b) : "";
}

// The game supplies the same 36 button records and one drag to the frame and
// input callbacks. A view can end while the process UI host remains alive.
internal sealed class QuickbarInput
{
    private bool _active;
    internal bool Active
    {
        get => _active;
        set
        {
            if (_active == value) return;
            if (!ReferenceEquals(this, QuickbarService.StandaloneInput))
                throw new InvalidOperationException("Stale quickbar view.");
            _active = value;
            try { QuickbarService.StandaloneViewChanged(value); }
            catch { _active = false; throw; }
        }
    }

    internal readonly QuickSlot[] Slots = new QuickSlot[QuickbarNative.Buttons];
    internal int MouseX = -1, MouseY = -1;
    internal int Modifiers { get; set; }
    internal bool Left { get; set; }
    internal bool Focused { get; set; }
    internal bool Typing { get; set; }
    internal bool NuiEditing { get; set; }
    internal readonly record struct KeyEvent(uint Code, string Name, bool Modifier, bool Escape, bool Backspace, bool Delete);
    internal KeyEvent? Key { get; set; }
    internal bool Matched { get; set; }

    internal bool HasButton(int button) => Active && (uint)button < Slots.Length;

    // Only CX calls Press after matching a chord. Even when command of the
    // player is suspended, the exact shortcut belongs to that consumer.
    internal bool CanPress(int button)
    {
        bool present = HasButton(button);
        if (Key.HasValue && present) Matched = true;
        return CX.Framework.RustHost.QuickbarCanPress(present, OptionsOpen, HasCreature, AiActive);
    }

    internal bool Modal { get; set; }
    internal bool NuiCovered { get; set; }
    internal bool GuiCovered { get; set; }
    internal bool HasCreature { get; set; }
    internal bool AiActive { get; set; }
    internal bool OptionsOpen { get; set; }
    internal bool Dragging { get; set; }
    internal QuickSlot Drag { get; set; }
    internal int DragColumns { get; set; }
    internal int DragRows { get; set; }

    internal required Action<int> Press { get; init; }
    internal required Func<int, int, bool> Swap { get; init; }
    internal required Func<int, string> TipText { get; init; }
    internal required Func<string, int> WindowKey { get; init; }
}
#endif