#if NWNANALOG_STANDALONE
using System.Reflection;
using CX.Ui;

namespace CX.Services.Spellbook;

public sealed partial class SpellbookService
{
    // UiInputService.CbMouseDown releases only the button that just opened
    // a spell shortcut. The actual mouse-up still belongs to RouteRelease.
    private static class PointerBinding
    {
        internal static readonly Func<byte, bool> ClearEngineButton = Bind();

        private static Func<byte, bool> Bind()
        {
            var method = typeof(UiInputService).GetMethod("ClearEngineButton",
                BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.DeclaredOnly,
                [typeof(byte)]);
            if (method == null || method.ReturnType != typeof(bool))
                throw new MissingMethodException(typeof(UiInputService).FullName, "ClearEngineButton");
            return method.CreateDelegate<Func<byte, bool>>();
        }
    }

    internal static void RequirePointerBinding() => _ = PointerBinding.ClearEngineButton;

    internal static bool UnclaimedMousePress(SpellbookWindowInput input, byte button, int x, int y)
    {
        if (!HasWindowInput || input != _windowInput || input.MouseX != x || input.MouseY != y ||
            !WindowChordGate(input) || !TryChordMouseDown(button, x, y, input.Modifiers))
            return false;

        if (!PointerBinding.ClearEngineButton(button))
            throw new InvalidOperationException("Spell shortcut has no matching unclaimed pointer press.");
        return true;
    }
}
#endif
