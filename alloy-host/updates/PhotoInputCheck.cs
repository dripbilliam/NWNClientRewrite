using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.Json;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;
using CX.Ui;
using CX.Services.Chat;
using CX.Services.Hotkeys;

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

    private static unsafe void CheckPhotoInput(DbId camera, Action<CameraService.Gate> tick, Action present, bool reentry, ExtenderLog log, HookService hooks)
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
        bool Send(int kind, int code = 0, bool repeat = false, int ctrl = 0, int symbol = 0, int gui = 0, int editing = 0, int back = 0, int strafe = 0)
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
                fields[15] = back;
                fields[19] = strafe;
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
        static RustHost.PhotoAnimView Timeline()
        {
            RustHost.PhotoAnimView v;
            Require(RustHost.cxrs_photo_anim_view(&v) == 1, "missing timeline.");
            return v;
        }
        void CheckEditor(Window panel)
        {
            // Field of view on the installed 640 by 360 panel.
            int x = (int)(panel.X + panel.W - 80), y = (int)panel.Y + 143;
            bool Route(int button, bool press) => HudPointer.Route(null, button, press, x, y, 0, false, false);
            using var completion = new NWNAnalog.Upgrade.ChatCompletionCheck();
            var input = completion.Input;
            // Chat's window is suspended while the OS window is foreground.
            input.Focused = false;
            var editKeys = source.GetProperty("keys").Deserialize<int[]>()!;
            bool Key(int index, bool ctrl = false, string typed = "") => Field(editKeys[index], ctrl, typed);
            bool Field(int code, bool ctrl, string typed)
            {
                fixed (byte* p = System.Text.Encoding.UTF8.GetBytes(typed + "\0"))
                    return LiveClient.ChatKeyboard(input, (uint)code, false, ctrl, false, true, p,
                        new UiInputService.EscUnder(false, false, 0));
            }
            void Click()
            {
                Route(0, false);
                Require(Route(1, true), "field press.");
                present();
                bool released = Route(1, false);
                Require(PhotoPanel.WindowTyping && panel.WantsKeyboard && released &&
                    UiHost.AnyKeyboardOwner && !UiHost.HasPointerGrab, $"field keyboard at {x},{y}.");
            }
            WindowInputs.SetCodepage(source.GetProperty("single").Deserialize<int[]>()!);
            try
            {
                ChatService.InstallStandalone(log, hooks, input, editKeys);
                ChatService.BeginStandaloneArea();
                ChatService.SetStandaloneForeground(true);
                Click();
                Require(!Send(1, editKeys[2]) && RustHost.FreeCamActive && Key(2) &&
                    !panel.WantsKeyboard && RustHost.FreeCamActive, "Escape leaked to the camera.");
                Click();
                Require(Key(5, true), "field select all.");
                input.Paste = "61";
                try { Require(Key(7, true), "field paste."); }
                finally { input.Paste = ""; }
                Require(Key(0) && !panel.WantsKeyboard && RustHost.FreeCamStats().Fov == 61,
                    $"Enter after paste, fov={RustHost.FreeCamStats().Fov}.");
                Click();
                Require(Key(15) && Key(1) && !panel.WantsKeyboard && RustHost.FreeCamStats().Fov == 62,
                    $"up and keypad Enter, fov={RustHost.FreeCamStats().Fov}.");
                Click();
                Require(Key(5, true) && Key(3) && Field('5', false, "5") && Field('7', false, "7") &&
                    Key(11) && panel.WantsKeyboard,
                    "text or Tab.");
                present();
                Require(RustHost.FreeCamStats().Fov == 57 && panel.WantsKeyboard, $"Tab field={RustHost.FreeCamStats().Fov}.");
                ChatService.SetStandaloneForeground(false);
                UiInputService.OnWindowEvent(UiInputService.SdlWindowFocusLost);
                Require(!panel.WantsKeyboard && !UiHost.AnyKeyboardOwner && !UiHost.HasPointerGrab &&
                    !ChatService.WantsKey && !input.Focused && RustHost.FreeCamActive,
                    $"focus loss panel={panel.WantsKeyboard} owner={UiHost.AnyKeyboardOwner} grab={UiHost.HasPointerGrab} chat={ChatService.WantsKey} camera={RustHost.FreeCamActive}.");
                ChatService.SetStandaloneForeground(true);
            }
            finally
            {
                ChatService.ReleaseStandalone();
                WindowInputs.ReleaseLanguage();
            }
            Require(!ChatService.StandaloneActive && !UiHost.AnyKeyboardOwner, "panel retained keyboard on disconnect.");
            Console.WriteLine("CX photo editor pointer=owned escape=field paste=61 nudge=62 tab=57 focus=released chat=inactive");
        }
        void CheckPanel()
        {
            var panel = UiHost.Windows.Single(w => w.DrawContent?.Method.DeclaringType == typeof(PhotoPanel));
            bool Hit() => UiHost.HitTest(panel.X + panel.W * .5f, panel.Y + panel.H * .5f) == panel;
            bool Drawn() => panel.Layer == UiLayer.BelowNui && panel.W > 0 && panel.H > 0 &&
                UiHostService.Windows(panel.DrawBand).VertN > 0 && Hit();
            bool Tap(string key) => Send(1, owner.Code(key)) && Send(2, owner.Code(key));
            Require(Send(1, down[1]) && RustHost.FreeCamActive && PhotoWindow.TakeHud() == 0, "toolset entry.");
            try
            {
                WindowInputs.PublishSession(true, hudHidden: true);
                var skin = PhotoPanel.WindowSkin;
                int shown = skin.CountFrameDraws(panel, present);
                Require(shown > 0 && !GameGate.InGame && GameGate.InWorld && Drawn(),
                    $"missing panel {panel.W}x{panel.H}, hit={Hit()}, vertices={UiHostService.Windows(panel.DrawBand).VertN}.");
                uint frame = skin.CheckResidentFrame(false);
                Require(Tap("Tab"), "hide panel.");
                present();
                Require(!Hit() && !RustHost.PhotoPanelShown, "hidden panel picked.");
                Require(skin.CheckResidentFrame(false) == frame, "hidden panel released its frame.");
                NWNAnalog.Upgrade.InteractKeyCheck.CheckWindow(owner, photo: true);
                Require(Tap("Tab"), "restore panel.");
                int restored = skin.CountFrameDraws(panel, present);
                Require(restored > 0 && Drawn() && skin.CheckResidentFrame(false) == frame, "show panel.");
                try
                {
                    PhotoWindow.StopStandalone(default);
                    throw new InvalidDataException("Photo Mode accepted release from the wrong camera.");
                }
                catch (InvalidOperationException e) when (e.Message == "CX refused Photo Mode release.") { }
                Require(PhotoWindow.Matches(camera, player) && RustHost.FreeCamActive &&
                    skin.CheckResidentFrame(false) == frame, "wrong camera retired photo artwork.");
                Require(PhotoWindow.Close(camera, player ^ 1).Warp == 0 && PhotoWindow.Matches(camera, player) &&
                    skin.CheckResidentFrame(false) == frame, "stale player retired photo artwork.");
                Console.WriteLine($"CX photo frame shown={shown} restored={restored} hidden=resident camera=refused stale=refused");
                Console.WriteLine("CX photo panel shown=drawn hide=unpicked restored=drawn");
                if (!reentry) CheckEditor(panel);
                // CX keeps edits across visits and stops playback on leave.
                // Clear only our private test track, via the panel's own Clear command.
                if (reentry)
                {
                    var retained = Timeline();
                    Require(retained.CamKeys == 2 && retained.State == 0 && retained.Lane == 1,
                        $"reentry keys={retained.CamKeys} state={retained.State} lane={retained.Lane}.");
                    const uint clear = 16;
                    Require(RustHost.cxrs_photo_anim_do(clear, 0, 0) == 1 && Timeline().CamKeys == 0, "clear prior track.");
                    Console.WriteLine("CX photo reentry retained=2 playing=false clear=accepted");
                }
                Require(Timeline().CamKeys == 0 && Tap("K") && Timeline().CamKeys == 1, "first camera key.");
                Send(0, strafe: 1);
                for (int i = 0; i < 5; ++i) tick(CameraService.Gate.Active);
                Require(Tap("K") && Timeline().CamKeys == 2, "second camera key.");
                Require(Send(1, owner.Code("F4"), ctrl: 1, symbol: layout[1]) && Timeline().CamKeys == 1 &&
                    Send(1, owner.Code("Y"), ctrl: 1) && Timeline().CamKeys == 2, "undo/redo camera key.");
                uint saved = Timeline().Stored;
                Require(Tap("R") && Timeline().Stored == saved + 1 && Timeline().CamKeys == 2, "replace camera point.");
                Send(0, back: 1);
                for (int i = 0; i < 42; ++i) tick(CameraService.Gate.Active);
                Send(0);
                present();
                Vector2* points = stackalloc Vector2[2];
                Vector2* path = stackalloc Vector2[16];
                uint count = RustHost.cxrs_photo_path_keys(points, 2);
                byte projected = RustHost.cxrs_photo_path_screen(path, 16);
                var v = Timeline();
                Console.WriteLine($"CX photo timeline keys={v.CamKeys} metres={v.CamMetres} lane={v.Lane} markers={count} path={projected}");
                Console.WriteLine($"CX photo points {points[0]}, {points[1]} samples={path[0]}..{path[15]}");
                Require(count == 2 && projected == 1 && float.IsFinite(Vector2.Distance(points[0], points[1])) &&
                    Vector2.Distance(points[0], points[1]) > .01f, "missing camera path.");
                for (int i = 0; i < 16; ++i)
                    Require(path[i].X >= 0 && path[i].X < CX.Alloy.PresentTarget.Width &&
                        path[i].Y >= 0 && path[i].Y < CX.Alloy.PresentTarget.Height, "path outside the live view.");
                Require(Vector2.Distance(points[0], path[0]) < .1f && Vector2.Distance(points[1], path[15]) < .1f,
                    "path endpoints do not match markers.");
                int other = -1;
                var worker = new System.Threading.Thread(() =>
                {
                    Vector2* marker = stackalloc Vector2[2];
                    other = (int)RustHost.cxrs_photo_path_keys(marker, 2);
                });
                worker.Start();
                worker.Join();
                Require(other == 0 && RustHost.cxrs_photo_path_keys(points, 2) == 2, "wrong-thread view.");
                void Drive(int expected)
                {
                    var input = new DriveWindow.WindowDrive { Forward = 1, CreatureType = world.CreatureType,
                        DriveEnabled = 1, AiFlags = 2 };
                    DriveWindow.BeforeStandalone(camera, ref input);
                    var stats = DriveWindow.AfterStandalone(input.Ticket, 0);
                    Require(input.Why == expected && input.Active == (expected == 0 ? 1 : 0) && stats.Sends == 0,
                        $"playback movement expected={expected} actual={input.Why} active={input.Active}.");
                }
                var drive = CameraModes.TopDown.Drive;
                try
                {
                    Require(!PhotoMode.Walk.Enforced && !drive.Enforced && drive.Enforce("1") &&
                        PhotoMode.Walk.Enforce("0"), "playback settings.");
                    // Drain unrelated resets in this isolated fixture. Only the scene
                    // walk should signal the jump back to the recorded track.
                    var beforePlay = DbCamera.PosOf(camera);
                    CX.Alloy.Fsr.TakeReset();
                    Require(Tap("P") && Timeline().State == 1 && !CX.Alloy.Fsr.TakeReset(), "playback key.");
                    Drive(10);
                    Require(PhotoMode.Walk.Enforce("1"), "walk setting.");
                    Drive(0);
                    tick(CameraService.Gate.Active);
                    var onTrack = DbCamera.PosOf(camera);
                    float jump = Vector3.Distance(beforePlay, onTrack);
                    Require(jump > 0 && CX.Alloy.Fsr.TakeReset() && !CX.Alloy.Fsr.TakeReset(),
                        $"no distinct history reset on the {jump} m playback jump.");
                    tick(CameraService.Gate.Active);
                    Require(Timeline().State == 1 && !CX.Alloy.Fsr.TakeReset(), "smooth playback reset history.");
                    Console.WriteLine($"CX photo cut jump={jump} reset=consumed steady=clear");
                    Require(Tap("P") && Timeline().State != 1, "pause key.");
                    Drive(10);
                }
                finally
                {
                    PhotoMode.Walk.Release();
                    drive.Release();
                    DriveWindow.StopStandalone(camera);
                    DriveWindow.StartStandalone(camera);
                }
            }
            finally
            {
                if (RustHost.FreeCamActive) Send(1, owner.Code("Escape"));
                WindowInputs.PublishSession(true);
                present();
            }
            Vector2* retired = stackalloc Vector2[2];
            Require(PhotoWindow.TakeHud() == 1 && !Hit() && RustHost.cxrs_photo_path_keys(retired, 2) == 0 &&
                RustHost.cxrs_photo_path_screen(retired, 2) == 0, "panel or path after exit.");
            Console.WriteLine("CX photo path panel=drawn points=2 samples=16 edit=replace,undo,redo walk=blocked,allowed,paused stale=refused");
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
                CheckMouseLook(camera, generation, view, player, owner, mouse, present, log, () =>
                    Require(Send(1, down[1]) && RustHost.PhotoPanelShown && PhotoWindow.TakeHud() == 0,
                        "F12 did not activate the toolset."));
                Require(!Send(9) && reply.Warp == 0 && reply.Captured == 0, "action capture leaked into Photo Mode.");
                Require(Send(1, down[1], true) && RustHost.FreeCamActive, "repeat toggled off.");
                int tab = owner.Code("Tab");
                Require(Send(1, tab) && !RustHost.PhotoPanelShown && Send(1, tab, true) && !RustHost.PhotoPanelShown &&
                    Send(2, tab) && Send(1, tab) && RustHost.PhotoPanelShown, "Tab panel key.");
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
                    Send(2, layout[0], symbol: layout[1], editing: 1), "binding or key release.");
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
                var entries = RustHost.FreeCamStats().Entries;
                var closed = PhotoWindow.Close(camera, player);
                Require(closed.Warp == 1 && closed.WarpX == press[4] && closed.WarpY == press[5] &&
                    !RustHost.FreeCamActive && PhotoWindow.TakeHud() == 1 && RustHost.PointerCaptureStats().Active == 0 &&
                    PhotoWindow.Close(camera, player).Warp == 0, "drag close did not restore once.");
                Require(!Send(0) && reply.Warp == 0 && !Send(9) && reply.Warp == 0 &&
                    reply.Captured == 0 && PhotoWindow.TakeHud() == -1 &&
                    RustHost.FreeCamStats() is { Armed: 1, Active: 0 } rebound && rebound.Entries == entries,
                    "rebind inherited a pointer, HUD change or new flight.");
                tick(CameraService.Gate.Active);
                HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected policy event."));
                try
                {
                    Require(Send(1, down[1]) && PhotoWindow.TakeHud() == 0 && Send(3, 3) && reply.Captured == 1,
                        "no active drag before server hold.");
                    Require(HotkeyServerLinkService.ReceiveStandalone("P6Gphoto.enabled=0"u8), "server hold.");
                    tick(CameraService.Gate.Active);
                    Require(!Send(9) && !RustHost.FreeCamActive && PhotoWindow.TakeHud() == 1 &&
                        reply.Warp == 1 && reply.WarpX == press[4] && reply.WarpY == press[5] &&
                        reply.Captured == 0 && RustHost.PointerCaptureStats().Active == 0 &&
                        !Send(9) && reply.Warp == 0, "server hold did not restore the drag once.");
                    Require(HotkeyServerLinkService.ReceiveStandalone("P6Gphoto.enabled="u8) &&
                        !PhotoMode.Enabled.Enforced, "server release.");
                }
                finally { HotkeyServerLinkService.StopStandalone(); }
                tick(CameraService.Gate.Active);
                Console.WriteLine("CX device held-drag capture=released origin=restored warp=once hud=restored");
                CheckPanel();
                NWNAnalog.Upgrade.InteractKeyCheck.CheckWindow(owner, photo: false);
                tick(CameraService.Gate.Active);
            }
            finally
            {
                PhotoWindow.StopStandalone(camera);
                up.Release();
                toggle.Release();
                PhotoKeys.Release(owner);
            }
            Require(PhotoPanel.WindowSkin.ReleasedForCheck, "retired photo window retained its skin.");
            Console.WriteLine("CX photo skin release=clean");
            Require(PhotoInput.cxrs_photo_window_event(camera.Value, player, ref reply, null, 0) == -1,
                "retired camera accepted input.");
        }
        finally
        {
            MouseLookService.ReleaseWindowTarget(generation, view, player);
        }
        Console.WriteLine("CX photo input keys=window remap=live layout=physical editing=guarded repeat=held drive=installed,modified wheel=roundtrip look=relative warp=once,close rebind=clean entries=retained focus=released stale=refused");
    }
}