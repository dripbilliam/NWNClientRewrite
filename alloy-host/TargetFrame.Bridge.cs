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
        internal PlateObject? Source { get; private set; }
        internal (int X, int Y) Pointer = (-1, -1);
        internal ChatPortraits? Art;
        internal Action? Record;
        internal PlateIdentity Identity;
        internal int Vertices;

        // The lock is owned by CX. Keep an object reference only while its
        // draw is recording. A later event checks the exact disclosure again.
        internal bool Resolve(uint id, out byte kind)
        {
            var target = read(id);
            if (target == null || Identity != target.Identity) Withdraw();
            kind = target?.Type ?? 0;
            if (target == null) return false;
            Source = target;
            Identity = target.Identity;
            return true;
        }

        private void Withdraw()
        {
            CancelStandaloneDrag();
            Identity = default;
            S.CachedId = 0;
            S.Rects = default;
            S.Name = S.Portrait = "";
        }

        private bool Current() => _frameSession == this && Showing && Identity.Id == TabTargetService.Lock &&
            read(Identity.Id)?.Identity == Identity;

        internal bool HitCurrent(float x, float y) => Hit(x, y) && Current();

        internal bool Button(bool down, int button, int x, int y)
        {
            if (Current()) return OnButton(down, button, x, y);
            if (_frameSession == this) Withdraw();
            return false;
        }

        internal bool Motion(int x, int y)
        {
            if (Current()) return OnMotion(x, y);
            if (_frameSession == this) Withdraw();
            return false;
        }

        internal void Observe()
        {
            if (_frameSession != this) throw new InvalidOperationException("Retired CX target recorder.");
            var list = UiHostService.Windows(S.Window!.DrawBand);
            int start = list.VertN;
            Vertices = 0;
            try
            {
                Record!();
                Vertices = list.VertN - start;
            }
            finally
            {
                Source = null;
                if (S.CachedId == 0 && Identity != default) Withdraw();
            }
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
            window.HitTestOverride = session.HitCurrent;
            window.OnMouseButton = session.Button;
            window.OnMouseMotion = session.Motion;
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
            if (S.Window is { } window)
            {
                UiHost.Unregister(window);
                window.HitTestOverride = null;
                window.OnMouseButton = null;
                window.OnMouseMotion = null;
                window.OnFocusLost = null;
                session.Art?.Dispose();
                window.DrawContent = null;
            }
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