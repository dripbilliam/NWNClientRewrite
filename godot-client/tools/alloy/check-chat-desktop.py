"""Run the private #39 functional check on a non-input Windows desktop."""
import argparse
import ctypes as c
from ctypes import wintypes as w
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import uuid

user = c.WinDLL("user32", use_last_error=True)
user.GetThreadDesktop.argtypes = [w.DWORD]
user.GetThreadDesktop.restype = w.HANDLE
user.OpenInputDesktop.argtypes = [w.DWORD, w.BOOL, w.DWORD]
user.OpenInputDesktop.restype = w.HANDLE
user.CreateDesktopW.argtypes = [w.LPCWSTR, w.LPCWSTR, w.LPVOID, w.DWORD, w.DWORD, w.LPVOID]
user.CreateDesktopW.restype = w.HANDLE
user.CloseDesktop.argtypes = [w.HANDLE]
user.GetUserObjectInformationW.argtypes = [w.HANDLE, c.c_int, w.LPVOID, w.DWORD, c.POINTER(w.DWORD)]
user.GetWindowThreadProcessId.argtypes = [w.HWND, c.POINTER(w.DWORD)]
user.GetWindowThreadProcessId.restype = w.DWORD
DESKTOP = "NWNANALOG_ALLOY_CHAT_DESKTOP"


def desktop_name(handle):
    buf = c.create_unicode_buffer(300)
    size = w.DWORD()
    if not handle or not user.GetUserObjectInformationW(handle, 2, buf, c.sizeof(buf), c.byref(size)):
        raise c.WinError(c.get_last_error())
    return buf.value


def input_desktop():
    handle = user.OpenInputDesktop(0, False, 1)  # DESKTOP_READOBJECTS
    try:
        return desktop_name(handle)
    finally:
        if handle:
            user.CloseDesktop(handle)


def verify(window):
    expected = os.getenv(DESKTOP, "")
    if not re.fullmatch(r"NWNAnalogChat[0-9a-f]{32}", expected) or expected == input_desktop():
        raise RuntimeError("Expected a private non-input desktop")
    tid = c.windll.kernel32.GetCurrentThreadId()
    if desktop_name(user.GetThreadDesktop(tid)) != expected:
        raise RuntimeError("Test process left the private desktop")
    if window:
        hwnd, pid = window
        owner = w.DWORD()
        thread = user.GetWindowThreadProcessId(hwnd, c.byref(owner))
        if not thread or owner.value != pid or desktop_name(user.GetThreadDesktop(thread)) != expected:
            raise RuntimeError("The session window is outside the test desktop")
    print("Verified non-input chat desktop")


def verify_report(report, streaming):
    if not (report.get("success") and report.get("functional_only") and report.get("isolatedChatDesktop")):
        raise RuntimeError("Missing successful isolated chat check")
    enabled = streaming == "On"
    bar = report["visits"][0].get("streamingResult", {})
    if not (bar.get("admitted") and bar.get("enabled") is enabled and bar.get("cleared") is enabled
            and bar.get("requested", 0) >= 128 and bar.get("resident") == bar["requested"]
            and bar.get("held") == 0 and (bar["busyVertices"] > 0) == enabled
            and (bar["completeVertices"] > 0) == enabled):
        raise RuntimeError(f"Incomplete streaming {streaming} result")


def run(streaming):
    import win32event
    import win32gui
    import win32process

    shell = shutil.which("pwsh.exe")
    if not shell or os.getenv(DESKTOP):
        raise RuntimeError("Run from a fresh PowerShell session")
    root = Path(__file__).resolve().parents[2]
    # Use the existing -RendererTrial instance on 5135.
    if any(k.startswith("NWNANALOG_ALLOY_") and k.endswith("_CHECK") and v == "1"
           and k != "NWNANALOG_ALLOY_FUNCTIONAL_CHECK" for k, v in os.environ.items()):
        raise RuntimeError("Start a separate chat run without other UI checks")
    run_name = "alloy-join-functional-gui39notice-desk39" + uuid.uuid4().hex[:12]
    profile = root.parent / ".cache" / "alloy-host" / "trial-profiles" / run_name
    profile.mkdir(parents=True, exist_ok=False)
    # v0.18.6 defaults to cycling channels. This trial exercises CX name completion.
    config = "post.scale=1\nchat.tab=1\nui.streaming=" + ("1" if streaming == "On" else "0") + "\n"
    (profile / "cx.cfg").write_text(config, encoding="utf-8")
    log = root / "reports" / (run_name + ".desktop.log")
    log.parent.mkdir(exist_ok=True)
    desktop = "NWNAnalogChat" + uuid.uuid4().hex
    before = input_desktop()
    foreground = win32gui.GetForegroundWindow()
    # No right to switch desktops. Only the trial uses the new desktop.
    handle = user.CreateDesktopW(desktop, None, None, 0, 0xC7, None)
    try:
        if desktop_name(handle) != desktop or input_desktop() != before:
            raise RuntimeError("Could not isolate the chat session")
        startup = win32process.STARTUPINFO()
        startup.lpDesktop = "WinSta0\\" + desktop
        env = dict(os.environ, NWNANALOG_ALLOY_CHAT_DESKTOP=desktop,
                   NWNANALOG_ALLOY_CHAT_CHECK="1", NWNANALOG_ALLOY_FUNCTIONAL_CHECK="1",
                   NWNANALOG_STREAM_TRIAL=streaming.lower(), NWNANALOG_CHAT_RUN=run_name,
                   NWNANALOG_CHAT_LOG=str(log))
        command = """
        $ErrorActionPreference = 'Stop'
        . ./tools/native-window-screen.ps1
        if ((Get-NativeSecondaryScreen) -lt 0) { throw 'No secondary display' }
        & ./join-native.ps1 -AlloyRenderer -AlloyLiveCheck -LocalOnly -Server 127.0.0.1:5135 -ShadowLights 4 -DetailedProfiling off -Run $env:NWNANALOG_CHAT_RUN *> $env:NWNANALOG_CHAT_LOG
        exit $LASTEXITCODE
        """
        args = [shell, "-NoLogo", "-NoProfile", "-NonInteractive", "-Command", command]
        print("Private chat check", run_name, "streaming", streaming, flush=True)
        process, thread, _, _ = win32process.CreateProcess(
            shell, subprocess.list2cmdline(args), None, None, False,
            0x08000000 | 0x4000, env, str(root), startup)
        thread.Close()
        try:
            win32event.WaitForSingleObject(process, win32event.INFINITE)
            status = win32process.GetExitCodeProcess(process)
        finally:
            process.Close()
        print("Input desktop unchanged", input_desktop() == before,
              "foreground unchanged", foreground == win32gui.GetForegroundWindow())
        if status:
            raise RuntimeError(f"Chat trial failed with exit {status}. See {log}")
        path = log.with_name(run_name + ".native.alloy.json")
        verify_report(json.loads(path.read_text(encoding="utf-8-sig")), streaming)
    finally:
        if handle:
            user.CloseDesktop(handle)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--streaming", choices=["On", "Off"])
    mode.add_argument("--window", type=int, nargs=2, metavar=("HWND", "PID"))
    args = parser.parse_args()
    if args.streaming:
        run(args.streaming)
    else:
        verify(args.window)
