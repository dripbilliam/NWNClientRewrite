#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;
using ImageHandle = CX.Services.Nui.NuiItemIcons.StandaloneImage;

namespace CX.Services.Nui;

public sealed unsafe partial class HeldImageService
{
    internal delegate ImageHandle? ImageLookup(nint context, string name, ImageHandle? previous);

    private sealed class Inputs(nint context, Func<(int, int)> pointer, ImageLookup lookup)
    {
        internal readonly nint Context = context;
        private readonly ServerWindowTextures _textures = new();
        private ImageHandle? _item;
        internal Window? Window;
        internal int X, Y, Vertices;

        internal (int, int) ReadPointer() => (X, Y) = pointer();
        internal int Texture(string name) => _textures.Use(Context, name, out _, out _, allowMissing: true);

        internal ImageHandle? HeldLook => _item;

        internal ImageHandle? Image(string name)
        {
            // Recheck disclosure while held, even when the policy did not change.
            var next = lookup(Context, name, _item);
            if (!ReferenceEquals(_item, next))
            {
                var prior = _item;
                _item = next;
                prior?.Dispose();
            }
            return next?.Known == true ? next : null;
        }

        internal void Drop()
        {
            var previous = _item;
            _item = null;
            try { previous?.Dispose(); }
            finally { _textures.Dispose(); }
        }

        internal void Observe()
        {
            if (Window == null || !ReferenceEquals(this, Owner(Context)))
                throw new InvalidOperationException("Detached held-image window.");
            var layer = UiHostService.Windows(Window.DrawBand);
            int before = layer.VertN;
            Vertices = 0;
            Frame();
            Vertices = (layer.VertN - before) / VertexBatch.Floats;
        }
    }

    private static bool _announcementsRegistered;
    private static Inputs? _inputs;
    private static Inputs Session => _inputs ?? throw new InvalidOperationException("No held-image session.");
    internal static bool OwnsStandalone(nint context) => _inputs?.Context == context;
    private static Inputs Owner(nint context) => OwnsStandalone(context) && NuiFlush.OwnsStandalone(context)
        ? Session : throw new InvalidOperationException("Stale held-image context.");

    internal static void StartStandalone(nint context, ExtenderLog log, Func<(int, int)> pointer, ImageLookup lookup)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(pointer);
        ArgumentNullException.ThrowIfNull(lookup);
        if (_inputs != null || _s.Ready || !NuiFlush.StandaloneLive || !NuiFlush.OwnsStandalone(context))
            throw new InvalidOperationException("Missing or busy held-image session.");
        _inputs = new(context, pointer, lookup);
        try
        {
            Prepare(log);
            if (!_announcementsRegistered)
            {
                // The connection is ready at login. The window belongs to a visible area.
                RegisterCapabilities(static () => _inputs is { } input &&
                    NuiFlush.StandaloneLive && NuiFlush.OwnsStandalone(input.Context));
                _announcementsRegistered = true;
            }
            NuiKnobs.HeldImage.Changed += Capabilities.Refresh;
        }
        catch { StopStandalone(context); throw; }
    }

    internal static void ShowStandalone(nint context)
    {
        var input = Owner(context);
        if (!ItemArtwork.Standalone || !GuiPass.Capturing || !TextRig.Ready)
            throw new InvalidOperationException("Missing held-image catalog or UI.");
        input.Window ??= RegisterWindow(input.Observe);
    }

    internal static void HideStandalone(nint context)
    {
        var input = Owner(context);
        if (input.Window == null) return;
        UiHost.Unregister(input.Window);
        input.Window = null;
        // The drag service installs its predicate once for the process.
        _s = new HeldState { DragOwns = _s.DragOwns, Log = _s.Log };
        input.Vertices = 0;
        NuiHitTest.StopWatching();
        input.Drop();
    }

    internal static void StopStandalone(nint context)
    {
        _ = Owner(context);
        try { HideStandalone(context); }
        finally
        {
            NuiKnobs.HeldImage.Changed -= Capabilities.Refresh;
            _inputs = null;
            _s = new HeldState { DragOwns = _s.DragOwns };
            ServerPolicy.Unhandle(HeldPicks.Prefix);
            HeldPicks.Release("");
        }
    }

    internal static (bool Active, bool Pending, HeldKind Kind, string Name, int X, int Y, int Vertices) StandaloneRead =>
        (_s.Model.Active, _s.Model.Pending, _s.Model.Kind, _s.Model.Name,
            _inputs?.X ?? 0, _inputs?.Y ?? 0, _inputs?.Vertices ?? 0);
}
#endif
