using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static int _unexpectedPhotoAction;

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static byte RejectPhotoAction(int serial, uint id)
    {
        ++_unexpectedPhotoAction;
        return 0;
    }

    private static unsafe void CheckPhotoInput(DbId camera, Action<CameraService.Gate> tick)
    {
        static void Require(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException("CX photo input " + detail);
        }

        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var source = doc.RootElement;
        var codes = source.GetProperty("settings_codes").Deserialize<Dictionary<string, int>>()!;
        var names = source.GetProperty("settings_names").Deserialize<Dictionary<int, string>>()!;
        var keys = source.GetProperty("settings_keys").Deserialize<uint[]>()!;
        var owner = new KeyNames.WindowKeys(keys[15], keys[16], keys[17], keys[18],
            name => codes.GetValueOrDefault(name), code => names.GetValueOrDefault(code, ""));
        var mouse = source.GetProperty("mouse_window").Deserialize<int[][]>()!;
        var press = mouse[8];
        var motion = mouse[14];
        var down = source.GetProperty("photo_key").Deserialize<int[]>()!;
        var layout = source.GetProperty("photo_layout").Deserialize<int[]>()!;
        var world = CameraWindow.StandaloneInputs(camera);
        uint player = world.Controlled;
        long view = long.Parse(Environment.GetEnvironmentVariable("NWNANALOG_TARGET_VIEW")!);
        const int generation = 1;
        Require(view != 0 && layout.Length == 3 && layout[0] == owner.Code("Y") &&
            layout[1] == owner.Code("Z") && layout[2] == 1 && down.Length == 117 && down[4] == 0 && down[1] == owner.Code("F12") &&
            owner.Code("Tab") > 0 && owner.Code("Tab") != KeyNames.Code("Tab") &&
            owner.Code("C") != KeyNames.Code("C") && press[0] == 3 && press[1] == 3 &&
            motion[0] == 5 && motion[6] != 0, "missing real keymap or pointer.");

        PhotoInput.Event reply = default;
        bool Send(int kind, int code = 0, bool repeat = false, int ctrl = 0, int symbol = 0, int gui = 0, int editing = 0)
        {
            int[] fields = new int[kind switch { 1 => 137, 2 => 25, 6 or 9 => 1, _ => 21 }];
            fields[0] = kind;
            if (fields.Length > 1)
            {
                fields[1] = code;
                fields[2] = repeat ? 1 : 0;
                fields[3] = press[4]; fields[4] = press[5];
                fields[5] = motion[6]; fields[6] = motion[7];
                fields[7] = press[8]; fields[8] = press[9]; fields[9] = press[10];
                fields[10] = gui;
                if (kind == 7) fields[11] = code;
                fields[12] = world.Combat;
                fields[13] = RustHost.FreeCamActive ? 0 : 1;
                if (kind == 1) down.CopyTo(fields, 20);
                if (kind is 1 or 2)
                {
                    fields[21] = symbol == 0 ? code : symbol;
                    fields[23] = ctrl;
                    fields[24] = editing;
                }
            }
            return PhotoInput.Deliver(camera, player, owner, fields, world.Position, -1, out reply);
        }
        var toggle = PhotoMode.ToggleKey;
        var up = PhotoMode.UpKey;
        Require(!toggle.Enforced && !up.Enforced && !RustHost.FreeCamActive, "dirty settings.");
        MouseLookService.BindWindowTarget(generation, view, player, &RejectPhotoAction);
        try
        {
            try
            {
                PhotoKeys.Bind(owner with { Key = _ => throw new InvalidDataException("Withdrawn keyboard.") });
                throw new InvalidDataException("Keyboard rollback failed.");
            }
            catch (InvalidDataException e) when (e.Message == "Withdrawn keyboard.") { }
            PhotoKeys.Bind(owner);
            try
            {
                Require(toggle.Enforce("F12"), "toggle setting.");
                try
                {
                    PhotoKeys.Release(owner with { });
                    throw new InvalidDataException("Accepted stale keyboard.");
                }
                catch (InvalidOperationException e) when (e.Message == "Stale Photo Mode keyboard.") { }
                Require(!Send(0) && toggle.Enforce("Y") &&
                    !Send(1, layout[0], symbol: layout[1], editing: layout[2]) &&
                    !RustHost.FreeCamActive && !Send(1, layout[1], symbol: layout[0]) &&
                    !RustHost.FreeCamActive && toggle.Enforce("F12"), "typed or transposed toggle.");
                Require(Send(1, down[1]) && RustHost.PhotoPanelShown && PhotoWindow.TakeHud() == 0,
                    "F12 did not activate the toolset.");
                Require(Send(1, down[1], true) && RustHost.FreeCamActive, "repeat toggled off.");
                int tab = owner.Code("Tab");
                Require(Send(1, tab) && !RustHost.PhotoPanelShown && Send(1, tab, true) && !RustHost.PhotoPanelShown &&
                    Send(2, tab) && Send(1, tab) && RustHost.PhotoPanelShown, "Tab panel key.");
                Require(Send(1, owner.Code("Z"), ctrl: 1) && Send(1, owner.Code("Y"), ctrl: 1), "undo and redo.");
                float z = RustHost.FreeCamStats().PosZ;
                Require(Send(1, owner.Code("Space")), "Space press.");
                tick(CameraService.Gate.Active);
                Require(RustHost.FreeCamStats().PosZ > z && Send(2, owner.Code("Space")), "Space motion or release.");
                int q = owner.Code("Q");
                Require(up.Enforce("Q") && !Send(1, q), "installed strafe did not win.");
                int original = down[5];
                down[5] = original | (2 << 8);
                Require(Send(1, q) && Send(2, q), "modified strafe reserved an unmodified flight key.");
                down[5] = original;
                Require(up.Enforce("F5") && !Send(1, owner.Code("F4"), symbol: owner.Code("F5")) &&
                    Send(1, owner.Code("F5"), symbol: owner.Code("F4")) &&
                    Send(2, owner.Code("F5"), symbol: owner.Code("F4")), "physical and logical conflict.");
                Require(up.Enforce("Y") && !Send(1, layout[0], symbol: layout[1], editing: 1) &&
                    Send(1, layout[0], symbol: layout[1]), "physical Y ignored.");
                var before = RustHost.FreeCamStats();
                tick(CameraService.Gate.Active);
                var after = RustHost.FreeCamStats();
                Require(after.PosZ > before.PosZ && after.Roll == before.Roll &&
                    Send(2, layout[0], symbol: layout[1], editing: 1) &&
                    Send(1, owner.Code("F4"), ctrl: 1, symbol: layout[1]), "binding, key release or logical undo.");
                Require(!Send(1, owner.Code("Escape"), editing: 1) && RustHost.FreeCamActive, "editor lost Escape.");
                float speed = PhotoMode.Speed.V;
                Require(Send(7, 1) && PhotoMode.Speed.V > speed && Send(7, -1) &&
                    MathF.Abs(PhotoMode.Speed.V - speed) < .001f, "wheel speed.");
                Require(!Send(3, 3, gui: 1) && reply.Captured == 0, "GUI overlap.");
                Require(Send(3, 3) && reply.Captured == 1 && RustHost.PointerCaptureStats().Active == 1, "right drag.");
                float yaw = RustHost.FreeCamStats().Yaw;
                Require(Send(5) && reply.Captured == 1 && RustHost.FreeCamStats().Yaw != yaw, "relative look.");
                Send(6);
                Require(reply.Captured == 0 && reply.Warp == 1 && reply.WarpX == press[4] && reply.WarpY == press[5] &&
                    RustHost.PointerCaptureStats().Active == 0 && !Send(9) && reply.Warp == 0, "restore after focus loss.");
                Require(Send(3, 3) && Send(4, 3) && reply.Captured == 0 && reply.Warp == 1, "right release.");
                Require(Send(3, 3) && Send(1, owner.Code("Escape")) && reply.Warp == 1 && reply.Captured == 0 &&
                    !RustHost.FreeCamActive && PhotoWindow.TakeHud() == 1 &&
                    _unexpectedPhotoAction == 0, "Escape or gameplay action.");
                Require(Send(1, down[1]) && Send(3, 3) && reply.Captured == 1, "close during drag.");
                var poll = new PhotoInput.Event();
                Require(!PhotoWindow.Matches(camera, player ^ 1) && PhotoWindow.Close(camera, player ^ 1).Warp == 0 &&
                    PhotoInput.cxrs_photo_window_event(camera.Value, player ^ 1, ref poll, null, 0) == -1 &&
                    RustHost.FreeCamActive && RustHost.PointerCaptureStats().Active == 1 &&
                    PhotoWindow.TakeHud() == 0, "stale player released active camera.");
                var closed = PhotoWindow.Close(camera, player);
                Require(closed.Warp == 1 && closed.WarpX == press[4] && closed.WarpY == press[5] &&
                    !RustHost.FreeCamActive && PhotoWindow.TakeHud() == 1 && RustHost.PointerCaptureStats().Active == 0 &&
                    PhotoWindow.Close(camera, player).Warp == 0, "drag close did not restore once.");
                tick(CameraService.Gate.Active);
            }
            finally
            {
                PhotoWindow.StopStandalone(camera);
                up.Release();
                toggle.Release();
                PhotoKeys.Release(owner);
            }
            Require(PhotoInput.cxrs_photo_window_event(camera.Value, player, ref reply, null, 0) == -1,
                "retired camera accepted input.");
        }
        finally
        {
            MouseLookService.ReleaseWindowTarget(generation, view, player);
        }
        Console.WriteLine("CX photo input keys=window remap=live layout=physical editing=guarded repeat=held drive=installed,modified wheel=roundtrip look=relative warp=once,close focus=released stale=refused");
    }
}