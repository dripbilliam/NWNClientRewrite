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
        internal void AttachHostWindow(nint hwnd, int interval)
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
            // TakeScreen chooses a swapchain mode before the first Present.
            // Match each caller's presentation interval from its first acquire.
            _scr.Interval = interval;
            _swap.Surface = surface;
            HostWindowHandle = hwnd;
        }

        internal nint HostWindowHandle { get; private set; }
        internal int HostInterval => _scr.Interval;
        internal bool HostFrameHeld => _held.Slot != null;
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
        private int _width, _height;
        private nint _ui;
        private bool _shown, _hiddenProbe;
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

        // The UI window stays in front and receives all input. Windows composes
        // its transparent client area over Alloy's own Vulkan window.
        internal void AttachBelow(VkBackend vk, nint ui)
        {
            RequireOwner();
            if (_backend != null || ui == 0 || GetWindowThreadProcessId(ui, out uint pid) == 0 ||
                pid != Environment.ProcessId)
                throw new InvalidOperationException("Expected the game's own window.");
            _ui = ui;
            PlaceBelow(_width, _height, false);
            vk.AttachHostWindow(_hwnd, 0);
            _backend = vk;
        }

        internal void PlaceBelow(int width, int height, bool show)
        {
            RequireOwner();
            var at = new Point();
            var info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
            Rect client = default;
            if (_ui == 0 || !GetClientRect(_ui, out client) || !ClientToScreen(_ui, ref at) ||
                client.Width != width || client.Height != height || width <= 0 || height <= 0 ||
                MonitorFromWindow(_ui, 0) != _monitor || !GetMonitorInfoW(_monitor, ref info) ||
                (info.Flags & 1) != 0 || at.X < info.Monitor.Left || at.Y < info.Monitor.Top ||
                at.X + width > info.Monitor.Right || at.Y + height > info.Monitor.Bottom)
            {
                Hide();
                throw new InvalidOperationException($"Alloy requires the entire {width}x{height} game viewport on its secondary display. Client {client.Width}x{client.Height} at {at.X},{at.Y}.");
            }

            _width = width;
            _height = height;
            if (!GetWindowRect(_hwnd, out var rect) || rect.Left != at.X || rect.Top != at.Y ||
                rect.Width != width || rect.Height != height || (show && (!_shown || GetWindow(_ui, 2) != _hwnd)))
            {
                // SWP_NOACTIVATE, optionally SWP_SHOWWINDOW. The insertion point is
                // immediately below the normal UI, never the top of the desktop.
                if (!SetWindowPos(_hwnd, _ui, at.X, at.Y, width, height, show ? 0x50u : 0x10u))
                    throw new Win32Exception();
            }
            VerifyPlacement();
            if (show) _shown = true;
            if (_shown && !Poll()) throw new InvalidOperationException("The Alloy world surface closed.");
        }

        internal void Hide()
        {
            RequireOwner();
            if (_shown) ShowWindow(_hwnd, 0);
            _shown = false;
        }

        internal nint Handle => _hwnd;

        internal void Attach(VkBackend vk, bool hidden)
        {
            RequireOwner();
            if (_backend != null) throw new InvalidOperationException("Window already attached.");
            VerifyPlacement();
            vk.AttachHostWindow(_hwnd, 1);
            _backend = vk;
            VerifyPlacement();
            _hiddenProbe = hidden;
            if (!hidden) ShowWindow(_hwnd, 4); // SW_SHOWNOACTIVATE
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
            if (IsWindowVisible(_hwnd) == _hiddenProbe) return false;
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
                rect.Left >= info.Monitor.Left && rect.Top >= info.Monitor.Top &&
                rect.Right <= info.Monitor.Right && rect.Bottom <= info.Monitor.Bottom &&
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
        private struct Point { public int X, Y; }
        [DllImport("user32.dll")] private static extern bool ClientToScreen(nint hwnd, ref Point point);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(nint hwnd, out uint process);
        [DllImport("user32.dll")] private static extern nint GetWindow(nint hwnd, uint relation);
        [DllImport("user32.dll", SetLastError = true)] private static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int w, int h, uint flags);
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
