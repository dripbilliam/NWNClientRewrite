using CX.Framework;
using NWNAnalog.AlloyHost;
using CX.Services.Camera;
using CX.Services.Hotkeys;
using CX.Services.Interact;

namespace NWNAnalog.Upgrade;

internal static class ServerReceiverCheck
{
    internal static void Camera(CX.Alloy.Db.DbId camera, Action<CameraService.Gate> tick, ExtenderLog log)
    {
        static void Check(bool value, string detail)
        {
            if (!value) throw new InvalidDataException("CX device camera " + detail);
        }
        ref var world = ref CameraWindow.StandaloneInputs(camera);
        var input = new PhotoWindow.Inputs
        {
            Camera = camera.Value, Controlled = world.Controlled, CreatureType = world.CreatureType,
            Position = world.Position, Combat = world.Combat, HudVisible = 1, ServerMax = -1
        };
        static bool Feed(ReadOnlySpan<byte> bytes) => HotkeyServerLinkService.ReceiveStandalone(bytes);
        var sends = new List<(byte, string)>();
        Check(!PhotoMode.Enabled.Enforced && PhotoMode.Enabled.V && ServerPolicy.Count == 0 &&
            ServerPolicy.Send == null && PhotoWindow.TakeHud() == -1, "dirty owner.");
        int serial = ServerPolicy.Session;
        HotkeyServerLinkService.StartStandalone(log, (minor, text) => sends.Add((minor, text)));
        try
        {
            PhotoWindow.Sync(camera, input);
            tick(CameraService.Gate.Active);
            Check(RustHost.FreeCamToggle().Outcome == 1 && PhotoWindow.TakeHud() == 0, "entry.");
            Check(Feed("P6Gfree.enabled=0"u8) && !PhotoMode.Enabled.V && PhotoMode.Enabled.Enforced, "hold.");
            tick(CameraService.Gate.Active);
            Check(!RustHost.FreeCamActive && PhotoWindow.TakeHud() == 1 &&
                RustHost.FreeCamToggle() is { Outcome: 2, RefusalKind: 6 }, "active exit and refusal.");
            PhotoWindow.StopStandalone(camera);
            PhotoWindow.Sync(camera, input);
            tick(CameraService.Gate.Active);
            Check(ServerPolicy.Session == serial && ServerPolicy.Count == 1 &&
                RustHost.FreeCamToggle() is { Outcome: 2, RefusalKind: 6 }, "rebind during hold.");
            Check(Feed("P6Gfree.enabled="u8) && !PhotoMode.Enabled.Enforced && PhotoMode.Enabled.V &&
                RustHost.FreeCamToggle().Outcome == 1 && PhotoWindow.TakeHud() == 0, "server release.");
            Check(Feed("P6Gphoto.enabled=0"u8), "new key.");
            tick(CameraService.Gate.Active);
            Check(!RustHost.FreeCamActive && PhotoWindow.TakeHud() == 1 && PhotoMode.Enabled.Enforced &&
                ServerPolicy.Emit("inspect", "7") && sends.Single() == (ServerPolicy.EventMinor, "inspect;7"), "event.");
        }
        finally
        {
            try { PhotoWindow.StopStandalone(camera); }
            finally { HotkeyServerLinkService.StopStandalone(); }
        }
        Check(ServerPolicy.Session == serial + 1 && ServerPolicy.Count == 0 && ServerPolicy.Send == null &&
            !PhotoMode.Enabled.Enforced && PhotoMode.Enabled.V && !ServerPolicy.Emit("inspect", "8"), "disconnect.");
        Console.WriteLine("CX device camera active=exited legacy=refused rebind=held release=entered current=exited event=once disconnect=clean");
    }

    internal static void CheckDeparture(ExtenderLog log, bool closeFirst, Action retire)
    {
        int serial = ServerPolicy.Session;
        int clears = 0;
        var key = InteractKnobs.DoorKey;
        string own = key.Own;
        void Cleared() => ++clears;
        if (!GameGate.InModule || ServerPolicy.Count != 0)
            throw new InvalidDataException("CX departure requires a live area without existing holds.");
        HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected UI event."));
        ServerPolicy.OnClear(Cleared);
        try
        {
            if (!HotkeyServerLinkService.ReceiveStandalone("P6Gfree.enabled=0\ninteract.doorkey=F9"u8) ||
                !PhotoMode.Enabled.Enforced || !key.Enforced || key.V != "F9" || key.Own != own)
                throw new InvalidDataException("CX missing restriction before area retirement.");
            if (closeFirst)
            {
                HotkeyServerLinkService.StopStandalone();
                if (clears != 1 || PhotoMode.Enabled.Enforced || key.Enforced || key.V != own || ServerPolicy.Send != null)
                    throw new InvalidDataException("CX delayed disconnect cleanup.");
            }
            retire();
            if (GameGate.InModule || clears != (closeFirst ? 1 : 0) || ServerPolicy.Session != serial + clears ||
                PhotoMode.Enabled.Enforced == closeFirst || (ServerPolicy.Send != null) == closeFirst ||
                key.Enforced == closeFirst || key.V != (closeFirst ? own : "F9"))
                throw new InvalidDataException($"CX policy lifetime at area exit closeFirst={closeFirst} clears={clears}.");
            if (!closeFirst && (!HotkeyServerLinkService.ReceiveStandalone("P6Gfree.enabled="u8) ||
                PhotoMode.Enabled.Enforced || !HotkeyServerLinkService.ReceiveStandalone("P6Gphoto.enabled=0\ninteract.doorkey=F7"u8) ||
                !PhotoMode.Enabled.Enforced || !key.Enforced || key.V != "F7" || key.Own != own))
                throw new InvalidDataException("CX receiver was lost between areas.");
        }
        finally
        {
            try { HotkeyServerLinkService.StopStandalone(); }
            finally { ServerPolicy.RemoveOnClear(Cleared); }
        }
        if (PhotoMode.Enabled.Enforced || ServerPolicy.Send != null || ServerPolicy.Count != 0 ||
            ServerPolicy.Session != serial + 1 || clears != 1 || key.Enforced || key.V != own)
            throw new InvalidDataException("CX policy was not retired exactly once.");
        Console.WriteLine($"CX device departure first={(closeFirst ? "disconnect" : "area")} clears=1 sessionDelta=1 camera=released sender=released interact=restored");
    }

    internal static void Run(ExtenderLog log, HookService hooks)
    {
        static void Check(bool valid, string step)
        {
            if (!valid) throw new InvalidDataException("CX receiver " + step);
        }
        static bool Refused(Action action)
        {
            try { action(); return false; }
            catch (InvalidOperationException) { return true; }
        }
        var sends = new List<(byte, string)>();
        void Send(byte minor, string text) => sends.Add((minor, text));
        void Open() => HotkeyServerLinkService.StartStandalone(log, Send);
        static void Stop() => HotkeyServerLinkService.StopStandalone();
        static bool Read(ReadOnlySpan<byte> bytes) => HotkeyServerLinkService.ReceiveStandalone(bytes);
        static bool Clean() => ServerPolicy.Count == 0 && !PhotoMode.Enabled.Enforced && PhotoMode.Enabled.V &&
            HotkeyStore.Armed.Count == 0 && HotkeyStore.Consented.Count == 0;

        new HotkeyServerLinkService().Initialize(log, hooks);
        Check(Clean() && ServerPolicy.Send == null && Refused(() => Read("P6Gphoto.enabled=0"u8)), "game hook.");
        int start = ServerPolicy.Session;
        bool nested = false;
        void OnClear() => nested = Refused(Open) && Refused(Stop) && Refused(() => Read("P6Gphoto.enabled=0"u8));
        ServerPolicy.OnClear(OnClear);
        try
        {
            Open();
            try
            {
                Check(Refused(Open) && !Read([]) && !Read("P6"u8) && !Read("p6G"u8) && !Read([80,54,2]),
                    "duplicate open or non-CX packet.");
                bool wrongOwner = false;
                var worker = new Thread(() => wrongOwner = Refused(Stop) && Refused(() => Read("P6Gphoto.enabled=0"u8)));
                worker.Start();
                worker.Join();
                Check(wrongOwner && Clean(), "thread ownership.");
                Check(Read("P6D"u8) && Read("P6B102,103"u8) && Clean() && sends.Count == 0, "unapproved keys.");
                Check(Read("P6Gfree.enabled=0"u8) && PhotoMode.Enabled.Enforced && !PhotoMode.Enabled.V &&
                    !PhotoMode.Enter.Enabled!() && ServerPolicy.Count == 1, "legacy hold.");
                Check(Read("P6Gfree.enabled="u8) && Clean() && PhotoMode.Enter.Enabled!(), "legacy release.");
                Check(Read("P6Gphoto.enabled=invalid"u8) && Clean(), "invalid value.");
                Check(Read("P6Gphoto.enabled=0"u8) && PhotoMode.Enabled.Enforced &&
                    Read("P6Gfree.*="u8) && Clean(), "former prefix release.");
                Check(General.Commands.Enforce("1"), "command setting.");
                try
                {
                    Check(CommandRegistry.Global.TryDispatch("/policy", out var report) &&
                        !string.IsNullOrEmpty(report), "policy command.");
                }
                finally { General.Commands.Release(); }
                int before = sends.Count;
                Check(!ServerPolicy.Emit("inspect", "bad;event") && ServerPolicy.Emit("inspect", "7") &&
                    sends.Count == before + 1 && sends[^1] == (ServerPolicy.EventMinor, "inspect;7"), "event.");
                Check(Read("P6Gphoto.enabled=0"u8) && PhotoMode.Enabled.Enforced, "before withdrawal.");
            }
            finally { Stop(); }
            Stop();
            Check(nested && ServerPolicy.Session == start + 1 && Clean() && ServerPolicy.Send == null &&
                !ServerPolicy.Emit("inspect", "8") && Refused(() => Read("P6Gphoto.enabled=0"u8)), "late event.");
            Open();
            try
            {
                Check(Clean() && Read("P6Gfree.enabled=0"u8) && PhotoMode.Enabled.Enforced &&
                    Read("P6Gphoto.enabled="u8) && Clean(), "readmission.");
            }
            finally { Stop(); }
            Check(Clean() && ServerPolicy.Session == start + 2, "stale admission.");
        }
        finally { ServerPolicy.RemoveOnClear(OnClear); }
        Console.WriteLine("CX server receiver original=unbound envelopes=checked consent=refused legacy=held current=held wildcard=released command=policy event=sent nested=refused thread=refused withdrawal=clean readmission=clean");
    }
}