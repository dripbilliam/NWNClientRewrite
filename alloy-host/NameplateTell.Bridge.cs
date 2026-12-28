#if NWNANALOG_STANDALONE
using CX.Ui;

namespace CX.Services.Nameplate;

public sealed unsafe partial class NameplateService
{
    private static long _standaloneClicks;

    private static void BindPlateButton(Window surface, PlateInput input)
    {
        var button = surface.OnMouseButton ?? throw new InvalidOperationException("Missing CX nameplate button.");
        _standaloneClicks = 0;
        surface.OnMouseButton = (down, code, x, y) =>
        {
            if (down) RetireExpiredHits(input);
            bool consumed = button(down, code, x, y);
            if (down && consumed && _recording != null) ++_standaloneClicks;
            return consumed;
        };
    }

    // The current buffer and table are published together on the window
    // thread. A new note for a reused ID cannot enter the table until the
    // next Draw drains it. Between draws the row can only be withdrawn.
    private static void RetireExpiredHits(PlateInput input)
    {
        int current = _hitCur;
        int count = _hitCount[current];
        var hits = _hits[current];
        int kept = 0;
        for (int i = 0; i < count; ++i)
        {
            if (ObservedPlate(hits[i].Id)?.Identity is not { } key || key.Area != input.Area ||
                key.Resolve(input) is not { Visible: true, Retired: false }) continue;
            if (kept != i) hits[kept] = hits[i];
            ++kept;
        }
        if (kept == count) return;
        Array.Clear(hits, kept, count - kept);
        _hitCount[current] = kept;
    }
}
#endif
