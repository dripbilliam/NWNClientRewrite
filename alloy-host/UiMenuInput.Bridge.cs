#if NWNANALOG_STANDALONE
using System.Reflection;
#endif

namespace CX.Ui;

// The menu-yield decision belongs to UiInputService, including when a stock
// panel also reports a hit at this pixel.
internal static class UiMenuInput
{
#if NWNANALOG_STANDALONE
    private static readonly Func<int, int, bool> Hit = Bind();

    private static Func<int, int, bool> Bind()
    {
        var method = typeof(UiInputService).GetMethod("MenuWindowAt",
            BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.DeclaredOnly,
            [typeof(int), typeof(int)]);
        if (method == null || method.ReturnType != typeof(bool))
            throw new MissingMethodException(typeof(UiInputService).FullName, "MenuWindowAt");
        return method.CreateDelegate<Func<int, int, bool>>();
    }

    internal static void RequireHit() => _ = Hit;
    internal static bool MenuWindowAt(int x, int y) => Hit(x, y);
#else
    internal static bool MenuWindowAt(int x, int y) => UiInputService.MenuWindowAt(x, y);
#endif
}
