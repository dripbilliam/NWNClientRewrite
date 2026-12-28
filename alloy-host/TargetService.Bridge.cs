#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;
using CX.Services.Camera;
using NWNAnalog.AlloyHost;
using unsafe TargetLabel = delegate* unmanaged[Cdecl]<ulong*, int, byte*, nuint, void>;

namespace NWNAnalog.AlloyHost
{
    [StructLayout(LayoutKind.Sequential)]
    public struct TargetQueueButton
    {
        internal uint Target;
        internal ushort Action, Group;
        internal long Serial;
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_tab_target_window_register(nint frames);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_tab_target_window_start(nint frames, int generation, long view, uint player,
            delegate* unmanaged[Cdecl]<uint, TabTargetService.WindowArea*, byte> area,
            delegate* unmanaged[Cdecl]<byte*, uint*, int> actor,
            delegate* unmanaged[Cdecl]<uint, long, long, float*, byte> highlight,
            delegate* unmanaged[Cdecl]<uint, long, long, byte, byte> mouse,
            delegate* unmanaged[Cdecl]<uint, long, long, int> attack,
            delegate* unmanaged[Cdecl]<TargetQueueButton*, int, ulong*, TargetLabel, int> queue,
            delegate* unmanaged[Cdecl]<int, int, uint, long, int> cancel);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern byte cxrs_tab_target_window_stop(int generation, long view, uint player);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_tab_target_window_click(int generation, long view, uint player,
            uint id, long native, long known, byte portrait, byte ctrl);

        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int cxrs_tab_target_window_key(int generation, long view, uint player,
            in TabTargetService.WindowKey key, byte keyboardMode, byte editing, byte dialog, MouseLookService.WindowAction* action);
    }
}

namespace CX.Services.Camera
{
    public sealed unsafe partial class TabTargetService
    {
        internal static void StartStandalone(int generation, long view, uint player,
            delegate* unmanaged[Cdecl]<uint, WindowArea*, byte> area,
            delegate* unmanaged[Cdecl]<byte*, uint*, int> actor,
            delegate* unmanaged[Cdecl]<uint, long, long, float*, byte> highlight,
            delegate* unmanaged[Cdecl]<uint, long, long, byte, byte> mouse,
            delegate* unmanaged[Cdecl]<uint, long, long, int> attack,
            delegate* unmanaged[Cdecl]<TargetQueueButton*, int, ulong*, TargetLabel, int> queue,
            delegate* unmanaged[Cdecl]<int, int, uint, long, int> cancel)
        {
            if (_targetKeys == null ||
                RustHost.cxrs_tab_target_window_start(FrameRegistry.Global.RustHandle, generation, view, player, area, actor, highlight, mouse, attack, queue, cancel) != 1)
                throw new InvalidOperationException("CX refused the TabTarget owner.");
        }

        internal static void StopStandalone(int generation, long view, uint player)
        {
            if (RustHost.cxrs_tab_target_window_stop(generation, view, player) != 1)
                throw new InvalidOperationException("Stale CX TabTarget owner.");
        }

        internal static bool ClickStandalone(int generation, long view, uint player,
            uint id, long native, long known, int portrait, int ctrl) =>
            RustHost.cxrs_tab_target_window_click(generation, view, player, id, native, known,
                checked((byte)portrait), checked((byte)ctrl)) switch
            {
                0 => false,
                1 => true,
                _ => throw new InvalidOperationException("CX refused a stale target or invalid press.")
            };

        internal static bool KeyStandalone(int generation, long view, uint player,
            in WindowKey key, int keyboardMode, bool editing, bool dialog, MouseLookService.WindowAction* action) =>
            RustHost.cxrs_tab_target_window_key(generation, view, player, key, checked((byte)keyboardMode),
                (byte)(editing ? 1 : 0), (byte)(dialog ? 1 : 0), action) switch
            {
                0 => false,
                1 => true,
                _ => throw new InvalidOperationException("CX refused the TabTarget key or release.")
            };

        internal static void RegisterWindow(ExtenderLog log, HookService hooks)
        {
            // Use CX's camera settings, status and key declarations. The standalone
            // session has no original game hooks to supply the post-present tick.
            new TabTargetService().Initialize(log, hooks);
            if (RustHost.TabTargetStats().Ready != 0 ||
                RustHost.cxrs_tab_target_window_register(FrameRegistry.Global.RustHandle) != 1)
                throw new InvalidOperationException("CX refused native TabTarget registration.");
        }
    }
}
#endif
