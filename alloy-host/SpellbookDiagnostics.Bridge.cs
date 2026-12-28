#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Ui;

namespace CX.Services.Spellbook;

public sealed partial class SpellbookService
{
    internal static SpellbookWindow StandaloneBook => _s.Book;
    internal static QuickcastWindow StandaloneQuickcast => _s.Qc;
    internal static SpellRadialWindow StandaloneRadial => _s.Radial;
    internal static CascadeMenu StandaloneContext => _s.CtxMenu;
    internal static SpellbookSnapshot StandaloneSnapshot => _s.Snap;
    internal static int StandaloneIconCount => _spellImages.Count;

    // Diagnostics may only inspect textures already held by the current windows.
    internal static uint ResidentSpellIcon(string name) =>
        _spellImages.TryGetValue(name, out var id) && TexRegistry.TryResident(id, out uint texture, out _)
            ? texture : 0;

    private static readonly List<(Window Window, Action Draw, Action Observe)> _spellObservers = new(4);
    private static (int Book, int Quickcast, int Radial, int Context) _spellDraws;
    internal static (int Book, int Quickcast, int Radial, int Context) StandaloneDraws => _spellDraws;

    private static void ObserveSpellWindows()
    {
        Observe(_s.BookWin, static () => ++_spellDraws.Book);
        Observe(_s.QcWin, static () => ++_spellDraws.Quickcast);
        Observe(_s.RadialWin, static () => ++_spellDraws.Radial);
        Observe(_s.CtxWin, static () => ++_spellDraws.Context);

        static void Observe(Window? window, Action submitted)
        {
            if (window?.DrawContent is not { } draw)
                throw new InvalidOperationException("Missing CX spell window draw callback.");

            // UiHost walks closed windows too. Only count the original content
            // callback when it emitted vertices into this window's draw band.
            void Record()
            {
                var layer = UiHostService.Windows(window.DrawBand);
                int first = layer.VertN;
                draw();
                if (TextRig.RecordingInto(layer) && layer.VertN > first) submitted();
            }
            _spellObservers.Add((window, draw, Record));
            window.DrawContent = Record;
        }
    }

    private static void ReleaseSpellObservers()
    {
        foreach (var (window, draw, observe) in _spellObservers)
            if (window.DrawContent == observe) window.DrawContent = draw;
        _spellObservers.Clear();
        _spellDraws = default;
    }
}
#endif
