using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using System.Runtime.InteropServices;
using CX.Ui;

#if NWNANALOG_STANDALONE
namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_load_bar_control(nint bar, byte attach,
            delegate* unmanaged[Cdecl]<nint, float, void> setter);

        internal static bool LoadBarStandalone(nint bar, bool attach) =>
            cxrs_load_bar_control(bar, attach ? (byte)1 : (byte)0,
                attach ? &NWNAnalog.AlloyHost.LoadingBarBinding.ReceiveStatus : null) != 0;
    }
}
#endif

namespace NWNAnalog.AlloyHost
{
    // Keep the generation-bearing object identity alongside the native shell.
    // A recycled address alone cannot authorize an update or end a later load.
    internal static class LoadingBarBinding
    {
        internal static TexId ArtTexture(DbId panel, string art, int parts)
        {
            int first = SceneDb.ObjPartFirst[panel.Index], found = 0;
            TexId image = default;
            for (int p = first; p < first + SceneDb.ObjPartCount[panel.Index]; ++p)
            {
                if (SceneDb.PartTexId[p * 4] == 0) continue;
                TexId tex = SceneDb.PartTex(p, 0);
                if (TexRegistry.Final(tex) || !TexRegistry.ResrefOf(tex).Equals(art, StringComparison.OrdinalIgnoreCase) ||
                    !image.IsNull && image != tex)
                    throw new InvalidDataException($"Unavailable LOAD_SCREEN bitmap {art} ({TexRegistry.StateOf(tex)}).");
                image = tex;
                ++found;
            }
            if (found == 0 || found != parts)
                throw new InvalidDataException($"Missing LOAD_SCREEN gui_replace01 binding for {art}.");
            return image;
        }

        internal static nint Attach(DbId bar)
        {
            nint shell = SceneDb.Objects.Valid(bar) ? Facade.ObjectShell(bar) : 0;
            if (shell == 0 || !RustHost.LoadBarStandalone(shell, true))
                throw new InvalidOperationException("Cannot bind CX loading bar.");
#if NWNANALOG_STANDALONE
            _control = (bar, shell);
#endif
            return shell;
        }

#if NWNANALOG_STANDALONE
        // CX can finish outside PrePresent, including on input or panel disposal.
        private static (DbId Bar, nint Shell)? _control;
        private static float? _delivered;
        private static bool _bakeDelivery;
        private static Exception? _failure;

        [UnmanagedCallersOnly(CallConvs = new[] { typeof(System.Runtime.CompilerServices.CallConvCdecl) })]
        internal static void ReceiveStatus(nint shell, float percent)
        {
            try
            {
                if (_control is not { } c || c.Shell != shell || !Owns(c.Bar, shell) ||
                    !float.IsFinite(percent) || percent is < 0 or > 100)
                    throw new InvalidOperationException("Invalid CX loading status delivery.");
                ApplyStatus(c.Bar, percent);
                // End clears CX's phase before issuing a final fill. A bake
                // sample is temporary if CX ends without issuing that fill.
                RustHost.LoadBarState(out _bakeDelivery, out _, out _);
                _delivered = percent;
            }
            catch (Exception error)
            {
                // Never unwind through the native callback.
                _failure ??= error;
            }
        }

        internal static float? Delivered(DbId bar, nint shell)
        {
            if (_failure != null) throw new InvalidOperationException("CX loading status delivery failed.", _failure);
            if (_control is not { } c || c.Bar != bar || c.Shell != shell)
                throw new InvalidOperationException("Stale CX loading status owner.");
            return _delivered;
        }

        // The current view lends its actual IDs for the PrePresent walk.
        // Do not use the last presented frame to describe the one being drawn.
        private static (DbId Bar, nint Shell, DbId Panel, TexId Art, DbId Player)? _view;

        internal static void Request(DbId bar, nint shell, DbId panel, string art, int parts, DbId player)
        {
            if (_view.HasValue || !Owns(bar, shell) || !SceneDb.Objects.Valid(panel) ||
                SceneDb.ObjAttachTo[bar.Index] != panel)
                throw new InvalidOperationException("Stale or duplicate CX loading view.");
            _view = (bar, shell, panel, ArtTexture(panel, art, parts), player);
        }

        internal static bool? PanelWait()
        {
            if (_view is not { } v || !Owns(v.Bar, v.Shell) || !SceneDb.Objects.Valid(v.Panel) ||
                SceneDb.ObjAttachTo[v.Bar.Index] != v.Panel || !SceneDb.ObjVisible[v.Panel.Index] ||
                !TexRegistry.Resident(v.Art)) return null;
            return !SceneDb.Objects.Valid(v.Player);
        }

        internal static void Presented(DbId bar, nint shell)
        {
            if (_view is not { } v || v.Bar != bar || v.Shell != shell || !Owns(bar, shell))
                throw new InvalidOperationException("Stale CX loading completion.");
            _view = null;
            _ = Delivered(bar, shell);
        }
#endif

        private static bool Owns(DbId bar, nint shell) =>
            shell != 0 && SceneDb.Objects.Valid(bar) && Facade.ObjectShell(bar) == shell && LoadScreen.Bar() == shell;

        internal static float Status(DbId bar, nint shell, float percent, float? cached = null)
        {
            if (!Owns(bar, shell)) throw new InvalidOperationException("CX lost its loading bar.");
#if NWNANALOG_STANDALONE
            if (Delivered(bar, shell) is float delivered)
            {
                if (!_bakeDelivery) return delivered;
                RustHost.LoadBarState(out bool baking, out _, out _);
                if (baking) return delivered;
                // This input may have been sent during the hold and never applied.
                _delivered = null;
                _bakeDelivery = false;
                cached = null;
            }
#endif
            if (cached is float previous) return previous;
            float status = LoadScreen.EngineStatus(shell, percent, LightmapBake.AreaHoldAvailable);
            ApplyStatus(bar, status);
            return status;
        }

        private static void ApplyStatus(DbId bar, float percent)
        {
            // CGuiStatusBar::SetStatus samples the percentage animation at percent / 30.
            ControlAnimation.Sample(bar, "percentage", percent / 30f);
        }

        internal static bool Release(DbId bar, nint shell)
        {
            if (!Owns(bar, shell)) return false;
#if NWNANALOG_STANDALONE
            _view = null;
#endif
            LoadScreen.End();
            if (!RustHost.LoadBarStandalone(shell, false))
                throw new InvalidOperationException("CX could not release the current loading bar.");
#if NWNANALOG_STANDALONE
            Exception? failure = _failure;
            _control = null;
            _delivered = null;
            _bakeDelivery = false;
            _failure = null;
            if (failure != null) throw new InvalidOperationException("CX loading status delivery failed.", failure);
#endif
            return true;
        }
    }
}
