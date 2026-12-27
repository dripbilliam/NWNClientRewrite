#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Nameplate;
using CX.Ui;

namespace CX.Services.Camera;

// One admission per area. Init creates CX's window, mover and callbacks.
// The caller owns the disclosed objects and the pointer, never a second frame.
internal static unsafe partial class TabTargetFrame
{
    private sealed class FrameSession(Func<uint, PlateObject?> read)
    {
        internal readonly Func<uint, PlateObject?> Read = read;
        internal (int X, int Y) Pointer = (-1, -1);
        internal ChatPortraits? Art;
        internal Action? Record;
        internal PlateIdentity Identity;
        internal int Vertices;

        internal void Observe()
        {
            var list = UiHostService.Windows(S.Window!.DrawBand);
            int start = list.VertN;
            Vertices = 0;
            Identity = default;
            Record!();
            Vertices = list.VertN - start;
            if (Vertices > 0 && S.CachedId != 0 && Read(S.CachedId) is { } target)
                Identity = target.Identity;
        }
    }

    private static FrameSession? _frameSession;
    internal static Window? StandaloneWindow => _frameSession == null ? null : S.Window;
    internal static bool Dragging => StandaloneWindow?.Frame?.Active == true;
    internal static int StandaloneVertices => _frameSession?.Vertices ?? 0;
    internal static PlateIdentity StandaloneIdentity => _frameSession?.Identity ?? default;
    internal static TabTargetCore.FrameRects StandaloneRects => StandaloneVertices == 0 ? default : S.Rects;
    internal static bool StandaloneNamed => StandaloneVertices > 0 && S.Name.Length != 0;
    internal static bool StandalonePortrait => StandaloneVertices > 0 && S.Portrait.Length != 0;

    internal static void InstallStandalone(ExtenderLog log, Func<uint, PlateObject?> read)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(read);
        if (_frameSession != null || S.Window != null)
            throw new InvalidOperationException("Target frame already registered.");
        if (!GuiPass.HasWindowInput || !GuiPass.Capturing || !GameGate.InModule || TexRegistry.TextureFiles is not { } files)
            throw new InvalidOperationException("Target frame requires a live HUD and catalog.");

        var session = _frameSession = new FrameSession(read);
        try
        {
            Init(log);
            var window = S.Window ?? throw new InvalidOperationException("CX did not register its target frame.");
            S.Skin.BindCatalog(files);
            session.Art = new ChatPortraits(window);
            session.Record = window.DrawContent;
            window.DrawContent = session.Observe;
        }
        catch { ReleaseStandalone(); throw; }
    }

    internal static void StandalonePointer(int x, int y)
    {
        if (_frameSession is { } session) session.Pointer = (x, y);
    }

    internal static void CancelStandaloneDrag()
    {
        if (StandaloneWindow is not { } window) return;
        CancelDrag();
        // A close press also grabs the pointer without starting a move.
        UiHost.ReleaseWindowGrab(window);
    }

    internal static void ReleaseStandalone()
    {
        if (_frameSession is not { } session) return;
        try
        {
            CancelStandaloneDrag();
            if (S.Window != null) UiHost.Unregister(S.Window);
            session.Art?.Dispose();
        }
        finally
        {
            _frameSession = null;
            S.Window = null;
            S.Frame = null;
            S.Log = null;
            S.Under = S.Over = null;
            S.CachedId = S.CachedKind = 0;
            S.Name = S.Portrait = "";
            S.Rects = default;
            S.RegionW = 0; // The next window needs its own cursor regions.
            S.Skin.ReleaseStandalone();
        }
    }
}
#endif