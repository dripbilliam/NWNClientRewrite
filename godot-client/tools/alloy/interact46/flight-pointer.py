"""Read Windows capture state for the foreground, secondary-screen #53 trial."""
import ctypes as c
from ctypes import wintypes as w
import sys

import win32api
import win32gui
import win32process


class ThreadInfo(c.Structure):
    _fields_ = [("size", w.DWORD), ("flags", w.DWORD), ("active", w.HWND),
                ("focus", w.HWND), ("capture", w.HWND), ("menu", w.HWND),
                ("move", w.HWND), ("caret", w.HWND), ("rect", w.RECT)]


def observe(hwnd, pid, held, origin):
    user = c.WinDLL("user32", use_last_error=True)
    # Use the same physical client pixels as the per-monitor-aware game.
    user.SetThreadDpiAwarenessContext.argtypes = [w.HANDLE]
    user.SetThreadDpiAwarenessContext.restype = w.HANDLE
    if not user.SetThreadDpiAwarenessContext(-4):
        raise c.WinError(c.get_last_error())
    thread, owner = win32process.GetWindowThreadProcessId(hwnd)
    if owner != pid or win32gui.GetForegroundWindow() != hwnd:
        raise RuntimeError("Expected the foreground trial window")
    monitor = win32api.GetMonitorInfo(win32api.MonitorFromWindow(hwnd, 0))
    if monitor["Flags"] & 1:
        raise RuntimeError("Expected a secondary display")
    info = ThreadInfo()
    info.size = c.sizeof(info)
    clip = w.RECT()
    if not user.GetGUIThreadInfo(thread, c.byref(info)) or not user.GetClipCursor(c.byref(clip)):
        raise c.WinError(c.get_last_error())
    if info.active != hwnd or info.capture != (hwnd if held else None):
        raise RuntimeError("Unexpected Windows capture owner")
    _, _, width, height = win32gui.GetClientRect(hwnd)
    left, top = win32gui.ClientToScreen(hwnd, (0, 0))
    client = (left, top, left + width, top + height)
    cursor = win32gui.ScreenToClient(hwnd, win32gui.GetCursorPos())
    center = width // 2, height // 2
    if not (0 <= origin[0] < width and 0 <= origin[1] < height) or origin == center:
        raise RuntimeError("Expected an off-center test point in the client")
    x, y, cx, cy = (user.GetSystemMetrics(index) for index in range(76, 80))
    desktop = x, y, x + cx, y + cy
    if (clip.left, clip.top, clip.right, clip.bottom) != (client if held else desktop):
        raise RuntimeError("Windows cursor confinement did not match capture state")
    if cursor != (center if held else origin):
        raise RuntimeError("Windows cursor did not reach the expected client pixel")


if __name__ == "__main__":
    window, process, captured, x, y = map(int, sys.argv[1:])
    observe(window, process, bool(captured), (x, y))
    print("Captured" if captured else "Free")
