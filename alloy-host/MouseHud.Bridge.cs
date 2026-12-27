#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Dialog;

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_hud_register(nint frames);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_mouse_hud_inputs(int generation, long view, uint player,
            byte cutscene, byte stockDialog);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_mouse_hud_hidden(int generation, long view, uint player);
    }
}

namespace NWNAnalog.AlloyHost
{
    internal static class MouseHudInput
    {
        internal static void Publish(int generation, long view, uint player, DbId camera)
        {
            if (WorldShaderInputs.CameraOwner is not { } input || input.Id != camera || !SceneDb.Cameras.Valid(camera))
                throw new InvalidOperationException("Missing active CX cursor camera.");
            if (RustHost.cxrs_mouse_hud_inputs(generation, view, player, (byte)(input.Cutscene ? 1 : 0),
                    (byte)(DialogService.StandaloneStock ? 1 : 0)) != 1)
                throw new InvalidOperationException("CX refused the HUD cursor inputs.");
        }

        internal static bool Hidden(int generation, long view, uint player) =>
            RustHost.cxrs_mouse_hud_hidden(generation, view, player) switch
            {
                0 => false,
                1 => true,
                _ => throw new InvalidOperationException("Stale CX HUD cursor owner.")
            };
    }
}
#endif