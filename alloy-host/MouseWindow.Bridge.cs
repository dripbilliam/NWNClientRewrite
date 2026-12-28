using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Camera;

#if NWNANALOG_STANDALONE
namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_mouse_dialog_camera(int generation, long view, uint player, byte state);
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_mouse_window_event(int generation, long view, uint player,
            ref MouseLookService.WindowInput input);
    }
}

namespace CX.Services.Camera
{
    public sealed unsafe partial class MouseLookService
    {
        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowInput
        {
            public int Kind, Code, Repeat, Modifier, X, Y, Dx, Dy, Width, Height, Focused, Blocked, GuiHit, CursorId;
            public int Captured, Warp, WarpX, WarpY, Replay, ReplayX, ReplayY;
            public float Turn, Tilt;
        }

        internal static bool SuppressDialogCamera(int generation, long view, uint player, byte state) =>
            RustHost.cxrs_mouse_dialog_camera(generation, view, player, state) switch
            {
                0 => false,
                1 => true,
                _ => throw new InvalidOperationException("Stale CX dialogue camera owner.")
            };

        internal static int WindowEvent(int generation, long view, uint player, ref WindowInput input)
        {
            int flags = RustHost.cxrs_mouse_window_event(generation, view, player, ref input);
            // Forward, mouse-look enabled, relative motion cleared by CX.
            return (uint)flags <= 7 ? flags : throw new InvalidOperationException("CX refused the window event.");
        }
    }
}
#endif

namespace NWNAnalog.AlloyHost
{
    internal static class MouseWindowInput
    {
        internal static void Deliver(int generation, long view, uint player, ReadOnlySpan<int> fields,
            Span<int> result, Span<float> turns)
        {
            if (fields.Length != 14 || result.Length != 11 || turns.Length != 2 ||
                (uint)fields[0] > 6 || (uint)fields[2] > 1 || (uint)fields[3] > 1 ||
                fields[8] <= 0 || fields[9] <= 0 || (uint)fields[10] > 1 ||
                (uint)fields[11] > 1 || (uint)fields[12] > 1)
                throw new ArgumentException("Invalid CX pointer event.");
            var input = new MouseLookService.WindowInput
            {
                Kind = fields[0], Code = fields[1], Repeat = fields[2], Modifier = fields[3],
                X = fields[4], Y = fields[5], Dx = fields[6], Dy = fields[7],
                Width = fields[8], Height = fields[9], Focused = fields[10], Blocked = fields[11],
                GuiHit = fields[12], CursorId = fields[13]
            };
#if NWNANALOG_STANDALONE
            result[0] = MouseLookService.WindowEvent(generation, view, player, ref input);
#else
            result[0] = MouseLookService.Window(ref input);
#endif
            result[1] = input.X;
            result[2] = input.Y;
            result[3] = input.Captured;
            result[4] = input.Warp;
            result[5] = input.WarpX;
            result[6] = input.WarpY;
            result[7] = input.Replay;
            result[8] = input.ReplayX;
            result[9] = input.ReplayY;
            result[10] = MouseLookService.ActionHeld ? 1 : 0;
            turns[0] = input.Turn;
            turns[1] = input.Tilt;
        }
    }
}