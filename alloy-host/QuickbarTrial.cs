using CX.Framework;
using CX.Services.Quickbar;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// The trial spans several real stock/custom view lifetimes. It never owns
// bindings or server policy. Restore only the settings the exercise touches.
internal sealed class QuickbarTrial : IDisposable
{
    private readonly (Knob Field, Action Restore)[] _saved = [
        Save(QuickbarKnobs.Enabled), Save(QuickbarKnobs.Replace), Save(QuickbarKnobs.Rows),
        Save(QuickbarKnobs.Arrange), Save(QuickbarKnobs.Size), Save(QuickbarKnobs.GapX), Save(QuickbarKnobs.GapY),
        Save(QuickbarKnobs.Locked), Save(QuickbarKnobs.LockSlots), Save(QuickbarKnobs.Labels), Save(QuickbarKnobs.Hidden),
        Save(QuickbarKnobs.Compass),
#if NWNANALOG_STANDALONE
        SavePlacement(QuickbarKnobs.Placement.Placed), SavePlacement(QuickbarKnobs.Placement.X), SavePlacement(QuickbarKnobs.Placement.Y),
        SavePlacement(QuickbarKnobs.Placement.AnchorPoint), SavePlacement(QuickbarKnobs.Placement.OffX), SavePlacement(QuickbarKnobs.Placement.OffY)
#else
        Save(QuickbarKnobs.Placed), Save(QuickbarKnobs.X), Save(QuickbarKnobs.Y)
#endif
    ];

#if NWNANALOG_STANDALONE
    internal static void CheckCompassSetting()
    {
        var master = QuickbarKnobs.Enabled;
        var compass = QuickbarKnobs.Compass;
        if (master.Enforced || compass.Enforced)
            throw new InvalidOperationException("Cannot exercise a server-controlled compass.");
        bool enabled = master.Own, saved = compass.Own;
        try
        {
            master.SetTransient(true);
            compass.SetTransient(false);
            if (QuickbarService.StandaloneCompass() || QuickbarService.StandaloneCompass())
                throw new InvalidDataException("The CX compass did not stay hidden.");
            master.SetTransient(false);
            if (!QuickbarService.StandaloneCompass() || compass.V)
                throw new InvalidDataException("The stock compass lost its master-off state.");
            master.SetTransient(true);
            if (QuickbarService.StandaloneCompass())
                throw new InvalidDataException("The original compass preference was lost.");
            compass.SetTransient(true);
            if (!QuickbarService.StandaloneCompass() || !compass.Enforce("0") ||
                QuickbarService.StandaloneCompass() || !compass.Own)
                throw new InvalidDataException("The CX compass did not respect a held preference.");
            compass.Release();
            if (!QuickbarService.StandaloneCompass() || !compass.Own)
                throw new InvalidDataException("The CX compass did not restore the user's preference.");
        }
        finally
        {
            compass.Release();
            compass.SetTransient(saved);
            master.SetTransient(enabled);
            QuickbarService.StandaloneCompass();
        }
    }

    internal static (bool Placed, float X, float Y, string Anchor, float OffsetX, float OffsetY) Position()
    {
        var p = QuickbarKnobs.Placement;
        return (p.Placed.Own, p.X.Own, p.Y.Own, p.AnchorPoint.Own, p.OffX.Own, p.OffY.Own);
    }

    internal static (int X, int Y) Grip(QuickbarLayout layout)
    {
        int x = (int)(layout.X + (QuickbarLayout.PadPx + layout.Grip * .5f) * layout.S);
        int y = (int)(layout.Y + layout.H * .5f);
        if (!layout.GripAt(x, y) || UiHost.HitTest(x, y) is not { } window || !QuickbarService.IsBar(window))
            throw new InvalidDataException("CX grip is missing or covered.");
        return (x, y);
    }

    internal static void CheckGroupedMove(QuickbarInput view, Action present)
    {
        var bar = QuickbarService.StandaloneLayout;
        var p = QuickbarKnobs.Placement;
        var before = Position();
        var origin = (bar.X, bar.Y);
        var (x, y) = Grip(bar);
        bool Send(int button, bool down, int px, int py)
        {
            view.MouseX = px;
            view.MouseY = py;
            if (button == 1) view.Left = down;
            return LiveClient.RouteHudPointer(null, button, down, px, py, 0, false, false);
        }
        if (QuickbarKnobs.Arrange.V == QuickbarKnobs.Loose || UiHost.HasPointerGrab ||
            !Send(1, true, x, y) || !QuickbarService.StandaloneMoving || !UiHost.HasPointerGrab ||
            !Send(0, false, x + 20, y - 60) || (bar.X, bar.Y) == origin || Position() != before)
            throw new InvalidDataException("CX did not move the group or saved before release.");
        if (!Send(1, false, x + 20, y - 60) || QuickbarService.StandaloneMoving || UiHost.HasPointerGrab ||
            QuickbarService.SlotDragging || !p.IsPlaced || !p.HasAnchor || (p.X.V, p.Y.V) != (bar.X, bar.Y))
            throw new InvalidDataException("CX did not commit the grouped position and anchor.");
        var saved = Position();
        QuickbarService.Relayout();
        present();
        if ((bar.X, bar.Y) != (saved.X, saved.Y) || Position() != saved)
            throw new InvalidDataException("Quickbar lost the placement on relayout.");
        _ = Grip(bar);
    }
#endif

    // CX commits grouped moves with Set. Restore the private profile even
    // if the writer ran while the moved layout was visible.
#if NWNANALOG_STANDALONE
    private static (Knob, Action) SavePlacement<T>(Knob<T> knob) => Save(knob, true);
#endif

    private static (Knob, Action) Save<T>(Knob<T> knob, bool persisted = false)
    {
        var original = knob.Own;
        return (knob, () =>
        {
            if (EqualityComparer<T>.Default.Equals(knob.Own, original)) return;
            // If the server took control mid-trial, Set restores the user's
            // underlying choice without overriding or releasing the hold.
            if (knob.Enforced || persisted && !KnobFile.Holding) knob.Set(original);
            else knob.V = original;
        });
    }

    internal void Apply(int banks, bool side, float size, float gap, bool locked, bool lockSlots,
                        bool labels, bool hidden)
    {
        if (_saved.Any(entry => entry.Field.Enforced))
            throw new InvalidOperationException("Cannot exercise a server-controlled layout.");
        if (banks is < 0 or > QuickbarLayout.Sets || !float.IsFinite(size + gap) ||
            size is < .5f or > 2f || gap is < 0 or > 12)
            throw new InvalidDataException("Invalid CX quickbar fixture.");
        QuickbarKnobs.Enabled.V = true;
        QuickbarKnobs.Replace.V = banks != 0;
        QuickbarKnobs.Rows.V = Math.Max(1, banks);
        QuickbarKnobs.Arrange.V = side ? QuickbarKnobs.SideBySide : QuickbarKnobs.Stacked;
        QuickbarKnobs.Size.V = size;
        QuickbarKnobs.GapX.V = gap;
        QuickbarKnobs.GapY.V = gap;
        QuickbarKnobs.Locked.V = locked;
        QuickbarKnobs.LockSlots.V = lockSlots;
        QuickbarKnobs.Labels.V = labels;
        QuickbarKnobs.Hidden.V = hidden;
        QuickbarService.Relayout();
        QuickbarService.LayoutChanged();
    }

    public void Dispose()
    {
        foreach (var entry in _saved) entry.Restore();
        QuickbarService.Relayout();
        QuickbarService.LayoutChanged();
    }
}
