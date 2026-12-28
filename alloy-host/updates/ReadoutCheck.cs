using System.Net;
using System.Net.Sockets;
using CX.Framework;
using CX.Services.Perf;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// Observe only presence, ownership and withdrawal. Do not export samples.
public static unsafe partial class LiveClient
{
    internal static void CheckReadout(ExtenderLog log, bool reentry, Action present)
    {
        static void Require(bool ok, string what)
        {
            if (!ok) throw new InvalidDataException("CX readout " + what);
        }
        static bool Chrome(Window window)
        {
            var list = UiHostService.Windows(window.DrawBand);
            foreach (ref readonly var cmd in list.Cmds.AsSpan(0, list.CmdN))
                if (cmd.Kind == UiDrawKind.Skin && cmd.First < _readoutEnd && cmd.First + cmd.Count > _readoutFirst)
                    return true;
            return false;
        }
        static bool Route(int button, bool down, int x, int y) =>
            HudPointer.Route(null, button, down, x, y, 0, false, false);

        var before = UiHost.Windows.ToArray();
        Require(GameGate.InGame && !FpsKnobs.Enabled.V && !FpsKnobs.Enabled.Enforced &&
            !ServerPing.StandaloneBound && !ServerPing.StandaloneRunning, "startup state.");
        using var sink = new Socket(AddressFamily.InterNetwork, SocketType.Dgram, ProtocolType.Udp);
        sink.Bind(new IPEndPoint(IPAddress.Loopback, 0));
        string peer = sink.LocalEndPoint!.ToString()!;
        InstallReadout(log);
        var window = _fpsWindow!;
        _checkReadout = true;
        try
        {
            try { InstallReadout(log); throw new InvalidDataException("Duplicate readout."); }
            catch (InvalidOperationException) { }
            try { ServerPing.BindStandalone("invalid"); throw new InvalidDataException("Accepted malformed peer."); }
            catch (ArgumentException) { }
            ServerPing.BindStandalone(peer);
            FpsOverlayService.VisibilityChanged();
            try { ServerPing.BindStandalone(peer); throw new InvalidDataException("Duplicate peer."); }
            catch (InvalidOperationException) { }
            present();
            Require(!ReadoutDrawn() && !ServerPing.StandaloneRunning && window.W == 0, "hidden start.");
            Require(Theme.IsNative && FpsKnobs.Enabled.Enforce("1"), "native theme and visibility.");
            for (int i = 0; i < 64 && !ReadoutDrawn(); i++) present();
            Require(ReadoutDrawn() && _readoutSkin?.Armed == true && Chrome(window),
                $"window text={ReadoutDrawn()} arm={_readoutSkin?.Armed} art={Chrome(window)} gate={GameGate.InGame}.");
            // The private socket deliberately has no responder. Retire a blocked receive.
            Require(ServerPing.StandaloneRunning && sink.Poll(1000000, SelectMode.SelectRead) &&
                sink.Available > 0 && ServerPing.LastMs < 0, "missing probe or spurious reply.");
            var under = window.DrawBand;
            Require(FpsKnobs.AboveNui.Enforce("1") && FpsKnobs.Opacity.Enforce("0"), "policy.");
            present();
            Require(window.DrawBand != under && ReadoutDrawn() && !Chrome(window), "raised text only.");
            FpsKnobs.Opacity.Release();
            present();
            Require(ReadoutDrawn() && Chrome(window), "frame restoration.");
            int x = (int)(window.X + window.W / 2), y = (int)(window.Y + window.H / 2);
            Route(0, false, x, y);
            Require(UiHost.HitTest(x, y) == window && Route(1, true, x, y) && UiHost.HasPointerGrab, "press.");
            float start = window.Y;
            Route(0, false, x - 20, y + 44);
            present();
            Require(ReadoutDrawn() && window.Y != start, "motion.");
            if (reentry)
            {
                UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
                Require(!UiHost.HasPointerGrab, "focus loss.");
                ServerPing.ReleaseStandalone();
                Require(!ServerPing.StandaloneBound && !ServerPing.StandaloneRunning, "active disconnect.");
                ServerPing.BindStandalone(peer);
                FpsOverlayService.VisibilityChanged();
                present();
                Require(!ReadoutDrawn() && !ServerPing.StandaloneRunning, "old readout after readmission.");
                for (int i = 0; i < 64 && !ServerPing.StandaloneRunning; i++) present();
                Require(ServerPing.StandaloneRunning, "same peer readmission.");
            }
            FpsKnobs.Enabled.Release();
            present();
            Require(!UiHost.HasPointerGrab && !ReadoutDrawn() && !ServerPing.StandaloneRunning &&
                ServerPing.StandaloneBound && ServerPing.LastMs < 0 && !window.Hit(x, y), "disable.");
            var skin = _readoutSkin!;
            ReleaseReadoutArt();
            Require(skin.ReleasedForCheck, "catalog release.");
        }
        finally
        {
            _checkReadout = false;
            ReleaseReadout();
            FpsKnobs.Enabled.Release();
            FpsKnobs.AboveNui.Release();
            FpsKnobs.Opacity.Release();
        }
        Require(UiHost.Windows.SequenceEqual(before) && !ServerPing.StandaloneRunning &&
            !ServerPing.StandaloneBound && ServerPing.LastMs < 0 && !UiHost.HasPointerGrab, "shutdown.");
        Console.WriteLine($"CX readout native=frame,text above=text drag=moved probe=sent reentry={reentry} retired=clean");
    }
}
