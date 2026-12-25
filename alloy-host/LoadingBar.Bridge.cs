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
        private static extern byte cxrs_load_bar_standalone(nint bar, byte attach);

        internal static bool LoadBarStandalone(nint bar, bool attach) =>
            cxrs_load_bar_standalone(bar, attach ? (byte)1 : (byte)0) != 0;
    }
}
#endif

namespace NWNAnalog.AlloyHost
{
    // Keep the generation-bearing object identity alongside the native shell.
    // A recycled address alone cannot authorize an update or end a later load.
    internal static class LoadingBarBinding
    {
        internal static nint Attach(DbId bar)
        {
            nint shell = SceneDb.Objects.Valid(bar) ? Facade.ObjectShell(bar) : 0;
            if (shell == 0 || !RustHost.LoadBarStandalone(shell, true))
                throw new InvalidOperationException("Cannot bind CX loading bar.");
            return shell;
        }

        private static bool Owns(DbId bar, nint shell) =>
            shell != 0 && SceneDb.Objects.Valid(bar) && Facade.ObjectShell(bar) == shell && LoadScreen.Bar() == shell;

        internal static float Status(DbId bar, nint shell, float percent)
        {
            if (!Owns(bar, shell)) throw new InvalidOperationException("CX lost its loading bar.");
            return LoadScreen.EngineStatus(shell, percent, LightmapBake.AreaHoldAvailable);
        }

        internal static bool Release(DbId bar, nint shell)
        {
            if (!Owns(bar, shell)) return false;
            LoadScreen.End();
            if (!RustHost.LoadBarStandalone(shell, false))
                throw new InvalidOperationException("CX could not release the current loading bar.");
            return true;
        }
    }
}
