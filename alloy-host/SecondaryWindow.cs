using System.ComponentModel;
using System.Runtime.InteropServices;
using CX.Graphics.Rhi;
using Vortice.Vulkan;

namespace CX.Graphics.Rhi
{
    internal sealed unsafe partial class VkBackend
    {
        // MakeSurface obtains its HWND exclusively through NWN's SDL. Supply the
        // host HWND to the same Win32 Vulkan entry point before the first Screen().
        // EnsureSwapchain, acquire, presentation and ReleaseWindow stay upstream.
        internal void AttachHostWindow(nint hwnd)
        {
            if (!Win || hwnd == 0 || !OnThread("attach host window") ||
                _swap.Surface.IsNotNull || _swap.Chain.IsNotNull || !_scr.Now.IsNull)
                throw new InvalidOperationException("Attach the host HWND before the first Vulkan acquire.");

            var info = new VkWin32SurfaceCreateInfoKHR { hinstance = GetModuleHandleW(null), hwnd = hwnd };
            VkSurfaceKHR surface;
            VkResult result = _vki.vkCreateWin32SurfaceKHR(&info, null, &surface);
            if (result != VkResult.Success)
                throw new InvalidOperationException($"vkCreateWin32SurfaceKHR failed ({result}).");
            VkBool32 supported;
            result = _vki.vkGetPhysicalDeviceSurfaceSupportKHR(_phys, _family, surface, &supported);
            if (result != VkResult.Success || !supported)
            {
                _vki.vkDestroySurfaceKHR(surface, null);
                throw new InvalidOperationException($"Queue family {_family} cannot present to the host HWND ({result}).");
            }
            _swap.Surface = surface;
        }

        internal bool AcquiredHostImage => _scr.Index >= 0 && !_scr.Now.IsNull;
        internal bool HostWindowAttached => _swap.Surface.IsNotNull && !_swap.Refused;
    }
}

namespace NWNAnalog.AlloyHost
{
    // Fixed-size borderless client. Keep the HWND alive until Alloy has released
    // all swapchain images, including when Windows asks us to close.
    internal sealed class SecondaryWindow : IDisposable
    {
        private readonly int _thread = Environment.CurrentManagedThreadId;
        private readonly string _className = $"NWNAnalog.Alloy.{Guid.NewGuid():N}";
        private readonly int _width, _height;
        private readonly nint _instance, _monitor;
        private nint _oldDpi, _hwnd;
        private bool _registered;
        private VkBackend? _backend;

        internal SecondaryWindow(int clientWidth, int clientHeight)
        {
            if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
            ArgumentOutOfRangeException.ThrowIfNegativeOrZero(clientWidth);
            ArgumentOutOfRangeException.ThrowIfNegativeOrZero(clientHeight);
            _width = clientWidth;
            _height = clientHeight;
            _oldDpi = SetThreadDpiAwarenessContext(-4); // PER_MONITOR_AWARE_V2
            if (_oldDpi == 0) throw new Win32Exception();
            try
            {
                // Match the Godot launcher's largest secondary work area.
                nint selected = 0;
                Rect work = default;
                if (!EnumDisplayMonitors(0, 0, (monitor, _, _, _) =>
                {
                    var info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
                    if (GetMonitorInfoW(monitor, ref info) && (info.Flags & 1) == 0 &&
                        info.Work.Width >= _width && info.Work.Height >= _height &&
                        (long)info.Work.Width * info.Work.Height > (long)work.Width * work.Height)
                        (selected, work) = (monitor, info.Work);
                    return true;
                }, 0)) throw new Win32Exception();
                if (selected == 0)
                    throw new InvalidOperationException($"No secondary display fits {_width} × {_height}.");
                _monitor = selected;
                _instance = GetModuleHandleW(null);
                var wc = new WindowClass { Instance = _instance, Name = _className, Procedure = Callback };
                if (RegisterClassW(ref wc) == 0) throw new Win32Exception();
                _registered = true;
                // WS_EX_NOACTIVATE | WS_EX_APPWINDOW, WS_POPUP without WS_VISIBLE.
                _hwnd = CreateWindowExW(0x08040000, _className, "NWNAnalog • Alloy", 0x80000000,
                    work.Left + (work.Width - _width) / 2, work.Top + (work.Height - _height) / 2,
                    _width, _height, 0, 0, _instance, 0);
                if (_hwnd == 0) throw new Win32Exception();
                VerifyPlacement();
            }
            catch { Dispose(); throw; }
        }

        internal void Attach(VkBackend vk)
        {
            RequireOwner();
            if (_backend != null) throw new InvalidOperationException("Window already attached.");
            VerifyPlacement();
            vk.AttachHostWindow(_hwnd);
            _backend = vk;
            VerifyPlacement();
            ShowWindow(_hwnd, 4); // SW_SHOWNOACTIVATE
            if (!Poll()) throw new InvalidOperationException("The Alloy window closed during startup.");
        }

        internal bool Poll()
        {
            RequireOwner();
            while (PeekMessageW(out var message, _hwnd, 0, 0, 1))
            {
                if (message.Id == 0x0012) { ShowWindow(_hwnd, 0); return false; } // WM_QUIT
                DispatchMessageW(ref message);
            }
            if (!IsWindowVisible(_hwnd)) return false;
            VerifyPlacement();
            if (_backend is not { HostWindowAttached: true })
                throw new InvalidOperationException("Alloy lost its Win32 Vulkan surface.");
            return true;
        }

        private void VerifyPlacement()
        {
            var info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
            if (MonitorFromWindow(_hwnd, 0) == _monitor && GetMonitorInfoW(_monitor, ref info) &&
                (info.Flags & 1) == 0 && GetWindowRect(_hwnd, out var rect) &&
                rect.Left >= info.Work.Left && rect.Top >= info.Work.Top &&
                rect.Right <= info.Work.Right && rect.Bottom <= info.Work.Bottom &&
                rect.Width == _width && rect.Height == _height && GetClientRect(_hwnd, out var client) &&
                client.Width == _width && client.Height == _height) return;
            ShowWindow(_hwnd, 0);
            throw new InvalidOperationException("The Alloy window must fit entirely on its original secondary display.");
        }

        private void RequireOwner()
        {
            ObjectDisposedException.ThrowIf(_oldDpi == 0, this);
            if (Environment.CurrentManagedThreadId != _thread)
                throw new InvalidOperationException("Use the Alloy window on its creating thread.");
        }

        public void Dispose()
        {
            if (_oldDpi == 0) return;
            RequireOwner();
            _backend?.ReleaseWindow();
            _backend = null;
            if (_hwnd != 0) DestroyWindow(_hwnd);
            if (_registered) UnregisterClassW(_className, _instance);
            SetThreadDpiAwarenessContext(_oldDpi);
            _oldDpi = 0;
        }

        private static readonly WindowProc Callback = (hwnd, msg, wp, lp) =>
        {
            if (msg is 0x0010 or 0x007e or 0x02e0) // close, display change, DPI change
            {
                ShowWindow(hwnd, 0);
                return 0;
            }
            return DefWindowProcW(hwnd, msg, wp, lp);
        };

        private delegate bool MonitorProc(nint monitor, nint dc, nint rect, nint data);
        private delegate nint WindowProc(nint hwnd, uint msg, nuint wp, nint lp);
        private struct Rect
        {
            public int Left, Top, Right, Bottom;
            public int Width => Right - Left;
            public int Height => Bottom - Top;
        }
        private struct MonitorInfo { public int Size; public Rect Monitor, Work; public uint Flags; }
        private struct Message { public nint Hwnd; public uint Id; public nuint Wp; public nint Lp; public uint Time; public int X, Y; public uint Private; }
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct WindowClass
        {
            public uint Style;
            public WindowProc Procedure;
            public int ClassExtra, WindowExtra;
            public nint Instance, Icon, Cursor, Brush;
            public string? Menu;
            public string Name;
        }

        [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern nint GetModuleHandleW(string? name);
        [DllImport("user32.dll", SetLastError = true)] private static extern nint SetThreadDpiAwarenessContext(nint context);
        [DllImport("user32.dll", SetLastError = true)] private static extern bool EnumDisplayMonitors(nint dc, nint clip, MonitorProc callback, nint data);
        [DllImport("user32.dll")] private static extern bool GetMonitorInfoW(nint monitor, ref MonitorInfo info);
        [DllImport("user32.dll")] private static extern nint MonitorFromWindow(nint hwnd, uint flags);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(nint hwnd, out Rect rect);
        [DllImport("user32.dll")] private static extern bool GetClientRect(nint hwnd, out Rect rect);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] private static extern ushort RegisterClassW(ref WindowClass wc);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern bool UnregisterClassW(string name, nint instance);
        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern nint CreateWindowExW(uint ex, string cls, string title, uint style, int x, int y, int w, int h, nint parent, nint menu, nint instance, nint param);
        [DllImport("user32.dll")] private static extern bool DestroyWindow(nint hwnd);
        [DllImport("user32.dll")] private static extern bool ShowWindow(nint hwnd, int command);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(nint hwnd);
        [DllImport("user32.dll")] private static extern nint DefWindowProcW(nint hwnd, uint msg, nuint wp, nint lp);
        [DllImport("user32.dll")] private static extern bool PeekMessageW(out Message msg, nint hwnd, uint min, uint max, uint flags);
        [DllImport("user32.dll")] private static extern nint DispatchMessageW(ref Message msg);
    }
}
