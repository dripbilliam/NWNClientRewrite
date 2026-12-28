#if NWNANALOG_STANDALONE
using System.Text;
using CX.Framework;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Spellbook;

// Physical window codes and callbacks belong to one admitted player.
// SpellbookConnection supplies the keys directly from the window.
internal sealed class SpellbookWindowInput : ITextInputKeys
{
    internal bool Focused { get; set; }
    internal bool Modal { get; set; }
    internal bool NuiEditing { get; set; }
    internal bool KeyboardMode { get; set; }
    internal bool NuiCovered { get; set; }
    internal bool GuiCovered { get; set; }
    internal bool Shift { get; set; }
    internal bool Ctrl { get; set; }
    internal bool Alt { get; set; }
    internal int MouseX { get; set; }
    internal int MouseY { get; set; }
    internal int Clicks { get; set; } = 1;
    internal uint Escape, Return, KpEnter, Tab, Up, Down, F2, E, Q;
    public required uint Backspace { get; init; }
    public required uint Delete { get; init; }
    public required uint Left { get; init; }
    public required uint Right { get; init; }
    public required uint Home { get; init; }
    public required uint End { get; init; }
    public required uint A { get; init; }
    public required uint C { get; init; }
    public required uint X { get; init; }
    public required uint V { get; init; }
    public required Func<string, bool> CopyText { get; init; }
    public required Func<string?> PasteText { get; init; }

    internal Func<string, int>? WindowKey { get; init; }
    internal Func<int, int, int>? StockQuickSlot { get; init; }
    internal Func<int, long, bool, bool>? AssignSpell { get; init; }

    internal int Modifiers => WindowFieldKeys.Modifiers(Shift, Ctrl, Alt);

    internal void Validate()
    {
        ArgumentNullException.ThrowIfNull(StockQuickSlot);
        ArgumentNullException.ThrowIfNull(AssignSpell);
        ReadOnlySpan<uint> keys = [Escape, Return, KpEnter, Backspace, Delete, Tab, Left, Right, Up,
            Down, Home, End, F2, A, C, E, Q, V, X];
        for (int i = 0; i < keys.Length; i++)
            if (keys[i] is 0 or > int.MaxValue || keys[..i].Contains(keys[i]))
                throw new InvalidDataException("Invalid or duplicate spell window key.");
    }
}

public sealed partial class SpellbookService
{
    private static SpellbookWindowInput? _windowInput;
    internal static SpellbookWindowInput WindowInput => _windowInput ??
        throw new InvalidOperationException("Spell window input has been released.");

    // Self-check windows use their own SDL keys, even during player admission.
    internal static SpellbookWindowInput? EditorInput(SpellbookWindow book) =>
        ReferenceEquals(book, _s.Book) ? WindowInput : null;
    internal static SpellbookWindowInput? EditorInput(SpellRadialWindow wheel) =>
        ReferenceEquals(wheel, _s.Radial) ? WindowInput : null;

    internal static bool EditorKey(TextInput field, uint key, int mods, out bool changed,
        SpellbookWindowInput? input) => input == null
            ? field.Key(key, mods, out changed)
            : field.Key(key, mods, out changed, input);

    // The stock panel provides the current CX scene hit on release. Only
    // QuickbarNative decides whether that hit can receive an assignment.
    internal static SpellbookWindowInput? QuickbarWindow =>
        AcceptsWindowInput && ActiveSpellPlayer != null ? _windowInput : null;

    internal static bool OwnsStandaloneWindow(Window? w) => _owner != null && w != null &&
        (w == _s.BookWin || w == _s.QcWin || w == _s.RadialWin || w == _s.CtxWin);
    internal static bool StandaloneKeyboard => _owner != null &&
        (_s.BookWin?.WantsKeyboard == true || _s.RadialWin?.WantsKeyboard == true ||
         _s.QcWin?.WantsKeyboard == true || _s.CtxWin?.WantsKeyboard == true);
    internal static bool StandaloneTyping => _owner != null &&
        (_s.BookWin?.WantsKeyboard == true || (_s.RadialWin?.WantsKeyboard == true && _s.Radial.Renaming));

    private static bool HasWindowInput => _windowInput != null && _s.Ready && _owner != null &&
        StandaloneSpellCatalog.Owner == _owner && GameGate.InGame;
    private static bool AcceptsWindowInput => HasWindowInput && WindowInput.Focused && !WindowInput.Modal;

    internal static bool StandaloneKey(uint key)
    {
        if (key == 0 || !HasWindowInput || (UiHost.AnyKeyboardOwner && !StandaloneKeyboard))
            return false;
        // Selective CX popup windows also need the dispatch walk even when
        // no editor has claimed the keyboard. UiHost owns order and consumption.
        if (AcceptsWindowInput && !WindowInput.NuiEditing &&
            UiHost.DispatchKey(key, WindowInput.Modifiers)) return true;
        WindowChord(key);
        return false;
    }

    internal static unsafe bool StandaloneText(string text)
    {
        if (!AcceptsWindowInput || WindowInput.NuiEditing || !StandaloneTyping || text.Length == 0) return false;
        if (text.Contains('\0')) throw new InvalidDataException("Embedded null in spell text.");
        fixed (byte* p = Encoding.UTF8.GetBytes(text + "\0"))
            return UiHost.DispatchText((nint)p);
    }
}
#endif