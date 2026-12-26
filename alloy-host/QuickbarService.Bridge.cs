#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;

namespace CX.Services.Quickbar;

public sealed unsafe partial class QuickbarService
{
    private static readonly Chords StandaloneChords = new();
    internal static QuickbarInput? StandaloneInput { get; private set; }
    private static QuickbarInput StandalonePointer => StandaloneInput is { Active: true } view
        ? view : throw new InvalidOperationException("Quickbar drew without an active view.");

    internal static QuickbarLayout StandaloneLayout => PrimaryLayout();
    internal static int StandaloneHeld => _cx.Held;

    // Observers use CX's own strip and held-set selection, including loose
    // rows. Placement and persistence belong to the service's WindowFrames.
    internal static QuickbarLayout StandaloneButtonLayout(int button, out int held)
    {
        var bar = button < 0 ? PrimaryLayout() : SlotBarLayout(button);
        held = _cx.LooseMode
            ? RustHost.QuickbarLooseBarSet(Array.IndexOf(_cx.Loose, bar), _cx.LooseCount, _cx.Held)
            : _cx.Held;
        return bar;
    }
    internal static bool StandaloneBinding => _cx.Binding;
    internal static bool StandaloneMoving => Placing;
    internal static bool StandaloneSkinArmed => _cx.Skin.Raw.Armed;
    internal static string StandaloneSkinMissing => _cx.Skin.Raw.Missing;
    internal static void StandaloneStopBinding() => StopBinding();

    internal static int StandaloneModifiers(bool shift, bool ctrl, bool alt) =>
        NWNAnalog.AlloyHost.WindowFieldKeys.Modifiers(shift, ctrl, alt);

    // The input dispatcher queries ownership before passing on a key event.
    // Only the actual dispatch can fire the winning consumer.
    internal static int StandaloneShortcut(int key, int modifiers) =>
        key > 0 && UiHost.ResolveChord(key) == StandaloneChords
            ? _cx.Keys.Match(key, ModsOf(modifiers)) : -1;

    internal static QuickSlot StandaloneSlot(int button) =>
        StandaloneInput is { Active: true } view && (uint)button < view.Slots.Length
            ? view.Slots[button] : default;

    private static void RequireStandaloneStart()
    {
        if (StandaloneInput == null || _cx.Armed || _window != null || _cx.Window != null)
            throw new InvalidOperationException("Quickbar startup requires its standalone owner.");
    }

    internal static void InstallStandalone(ExtenderLog log, HookService hooks, QuickbarInput input)
    {
        ArgumentNullException.ThrowIfNull(input);
        var frames = FrameRegistry.Global;
        if (StandaloneInput != null || input.Active || frames.Sealed ||
            WindowSnap.HasSource(WindowSnap.Order.Quickbar) ||
            frames.Names(FramePhase.Start).Contains("Quickbar.models"))
            throw new InvalidOperationException("Quickbar requires one owner before frame registration closes.");
        StandaloneInput = input;
        try
        {
            new QuickbarService().Initialize(log, hooks);
            if (!_cx.Armed || _cx.Window == null || _window == null ||
                !WindowSnap.HasSource(WindowSnap.Order.Quickbar) ||
                frames.Names(FramePhase.Start).Count(n => n == "Quickbar.models") != 1)
                throw new InvalidOperationException("CX did not start the quickbar.");
            // Preserve the original hit test for every strip. Supply the
            // window input state here as drop queries go through UiHost.HitTest
            // without calling SlotAt.
            var window = _cx.Window;
            var hit = window.HitTestOverride ?? throw new InvalidOperationException("Missing CX quickbar hit test.");
            window.HitTestOverride = (x, y) => input.Active && input.Focused && !input.Modal &&
                !input.GuiCovered && !window.CoveredByNui(input.NuiCovered) && hit(x, y);

            // CX constructs both windows in Initialize. They belong to the
            // selected HUD view, which can change without replacing the device.
            UiHost.Unregister(_cx.Window);
            UiHost.Unregister(_window);
            RustHost.QuickbarSetCxArmed(false);
        }
        catch { ReleaseStandalone(); throw; }
    }

    internal static void StandaloneViewChanged(bool active)
    {
        if (active)
        {
            var files = TexRegistry.TextureFiles ?? throw new InvalidOperationException("Missing quickbar catalog.");
            try
            {
                if (QuickbarKnobs.Cx)
                {
                    KeysChanged();
                    _cx.Skin.Raw.BindCatalog(files);
                    _cx.TipSkin.Raw.BindCatalog(files);
                    if (Theme.IsNative && !_cx.Skin.Raw.Arm(_log, ""))
                        throw new InvalidDataException($"Missing quickbar skin {_cx.Skin.Raw.Missing}.");
                }
                Relayout();
                LayoutChanged();
                UiHost.Register(_cx.Window!);
                UiHost.SendToBack(_cx.Window!);
                UiHost.Register(_window!);
                RustHost.QuickbarSetCxArmed(true);
                return;
            }
            catch { WithdrawView(); throw; }
        }
        WithdrawView();
    }

    private static void WithdrawView()
    {
        RustHost.QuickbarSetCxArmed(false);
        StopBinding();
        CancelMovers();
        if (_cx.Window != null) UiHost.Unregister(_cx.Window);
        if (_window != null) UiHost.Unregister(_window);
        _cx.Tip.Cut();
        _cx.TipButton = _cx.SlotFrom = -1;
        _cx.TipText = "";
        _cx.SlotDrag = _cx.WasDown = false;
        _cx.HoveredItem = Inventory.InventoryModel.Invalid;
        _cx.Held = 0;
        _cx.Layout.W = _cx.Layout.H = 0;
        foreach (var row in _cx.Loose) row.W = row.H = 0;
        _cx.Skin.Raw.ReleaseStandalone();
        _cx.TipSkin.Raw.ReleaseStandalone();
        if (_cx.TextPx > 0f) TextRig.ReleaseFace(_cx.Typeface, _cx.TextPx, FaceOwner);
        _cx.Text = null;
        _cx.TextPx = 0;
        _cx.AtlasEpoch = -1;
        Sleep();
    }

    internal static void ReleaseStandalone()
    {
        if (StandaloneInput is not { } input) return;
        if (input.Active) input.Active = false;
        else WithdrawView();
        UiHost.RemoveChordConsumer(StandaloneChords);
        WindowSnap.Unregister(WindowSnap.Order.Quickbar);
        _cx = new QuickbarBarState();
        _window = null;
        _log = null;
        StandaloneInput = null;
    }
}
#endif