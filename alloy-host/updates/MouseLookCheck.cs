using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static int _lookReads;
    private static MouseLookService.WindowAim _lookArea;

    [System.Runtime.InteropServices.UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static unsafe byte ReadLookArea(MouseLookService.WindowAim* input)
    {
        if (input == null || _lookArea.Objects == null) return 0;
        *input = _lookArea;
        ++_lookReads;
        return 1;
    }

    private static unsafe void CheckMouseLook(DbId camera, int generation, long view, uint player,
        KeyNames.WindowKeys keys, int[][] mouse, Action present, ExtenderLog log, Action enterPhoto)
    {
        var mode = CameraModes.TopDown;
        int writes = KnobFile.Writes;
        if (CameraService.Mode != 1 || CameraWindow.StandaloneInputs(camera).Controlled != player ||
            !GameGate.InGame || !KnobFile.Holding || mode.Action.Enforced || mode.Right.Enforced ||
            mode.Action.V || !mode.Look.V || !mode.Enabled.V || keys.Alt != mouse[4][1])
            throw new InvalidDataException($"Missing active mouse camera, mode={CameraService.Mode} game={GameGate.InGame}.");

        bool focused = RustHost.UiAppFocused();
        int before = _lookReads;
        var controlled = CameraWindow.StandaloneInputs(camera);
        MouseLookService.WindowObject self = new() { Id = player, Kind = controlled.CreatureType, Pos = controlled.Position };
        int[] reply = new int[11];
        float[] turns = new float[2];
        void Send(int sample, bool held, bool captured, int restore = -1, bool turn = false)
        {
            var e = mouse[sample];
            if (e[0] != 6) MouseHudInput.Publish(generation, view, player, camera);
            MouseWindowInput.Deliver(generation, view, player, e, reply, turns);
            if ((reply[0] & 2) == 0 || (reply[3] != 0) != captured || (reply[4] != 0) != (restore >= 0) ||
                (reply[10] != 0) != held || MouseLookService.ActionHeld != held ||
                (RustHost.PointerCaptureStats().Active != 0) != captured ||
                Crosshair.Visible != (held && GameGate.InGame) || (turns[0] != 0) != turn || (turns[1] != 0) != turn ||
                !float.IsFinite(turns[0]) || !float.IsFinite(turns[1]) ||
                held && (reply[1] != e[8] / 2 || reply[2] != e[9] / 2) ||
                restore == 0 && (reply[5] != e[8] / 2 || reply[6] != e[9] / 2) ||
                restore > 0 && (reply[5] != mouse[restore][4] || reply[6] != mouse[restore][5]))
                throw new InvalidDataException($"CX mouse sample {sample}, reply={string.Join(',', reply)} turns={string.Join(',', turns)} crosshair={Crosshair.Visible} {MouseLookService.Report()}");
        }

        using var events = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var fractional = events.RootElement.GetProperty("mouse_fractional").EnumerateArray().Select(v => v.GetInt32()).ToArray();
        void Fractional(bool cleared)
        {
            if (fractional[0] != 5 || fractional[6] != 0 || fractional[7] != 0)
                throw new InvalidDataException("Missing subpixel mouse input.");
            MouseHudInput.Publish(generation, view, player, camera);
            MouseWindowInput.Deliver(generation, view, player, fractional, reply, turns);
            if ((reply[0] & 4) != (cleared ? 4 : 0) || turns[0] != 0 || turns[1] != 0)
                throw new InvalidDataException($"Wrong CX fractional motion result {reply[0]}.");
        }

        void Dialog(bool suppress)
        {
            if (MouseLookService.SuppressDialogCamera(generation, view, player, 1) != suppress ||
                MouseLookService.SuppressDialogCamera(generation, view, player, 2) ||
                RustHost.cxrs_mouse_dialog_camera(generation + 1, view, player, 1) != -1 ||
                RustHost.cxrs_mouse_dialog_camera(generation, view + 1, player, 1) != -1 ||
                RustHost.cxrs_mouse_dialog_camera(generation, view, player ^ 1, 1) != -1)
                throw new InvalidDataException("Incorrect CX dialogue camera admission.");
        }

        MouseLookService.StartStandalone(log, keys);
        try
        {
            RustHost.UiSetAppFocused(true);
            _lookArea = MouseAimInput.Read(camera, SceneDb.CamScene[camera.Index], player, &self, 1);
            MouseLookService.BindWindowAim(generation, view, player, &ReadLookArea);
            Dialog(false);
            if (!mode.Action.Enforce("1") || !MouseLookService.ActionAllowedIn(1))
                throw new InvalidDataException("CX rejected the active action setting.");
            Send(0, false, false);
            Send(14, true, true, turn: true);
            Fractional(true);
            Dialog(true);
            present();
            if (!Crosshair.Visible || !MouseLookService.ActionHeld ||
                MouseLookService.WalkAllowed(generation, view, player) ||
                !MouseLookService.HideStandalone(generation, view, player, player) ||
                MouseLookService.HideStandalone(generation, view, player, 0))
                throw new InvalidDataException("Action hold did not suppress walking and self picking.");
            if (_lookReads != before + 1 || RustHost.MouseLookReport().Scanned != 1 ||
                RustHost.AimAssistTarget != 0 || !RustHost.TargetFireReady || !RustHost.AimAssistReady)
                throw new InvalidDataException($"CX failed to scan the installed owner, reads={_lookReads - before}.");
            WindowInputs.PublishSession(true, hudHidden: true);
            Send(14, true, true, turn: true);
            present();
            var report = RustHost.MouseLookReport();
            if (!MouseLookService.ActionHeld || GameGate.InGame || !GameGate.InWorld ||
                Crosshair.Visible || report.CrosshairVisible != 0 || !RustHost.AimAssistReady ||
                RustHost.TargetFireReady || _lookReads != before + 2 || RustHost.AimAssistTarget != 0)
                throw new InvalidDataException($"CX lost hidden HUD aim or enabled firing, reads={_lookReads - before}.");
            WindowInputs.PublishSession(true);
            Send(14, true, true, turn: true);
            present();
            if (_lookReads != before + 3 || !RustHost.AimAssistReady || !RustHost.TargetFireReady)
                throw new InvalidDataException("CX lost active aim on HUD return.");
            Send(4, false, false, restore: 0);
            Send(14, false, false);
            Fractional(false);
            Dialog(true);
            Send(5, true, true);
            Send(15, false, false, restore: 0);
            Send(0, false, false);
            if (!MouseLookService.WalkAllowed(generation, view, player) ||
                MouseLookService.HideStandalone(generation, view, player, player))
                throw new InvalidDataException("CX retained action gates on focus loss.");

            mode.Action.Release();
            Dialog(false);
            Send(6, false, true);
            Send(14, false, true, turn: true);
            Send(7, false, false, restore: 6);
            if (!mode.Right.Enforce("1")) throw new InvalidDataException("CX rejected right-drag.");
            Send(8, false, false);
            if ((reply[0] & 1) != 0) throw new InvalidDataException("Pending right press escaped.");
            Send(9, false, false);
            if ((reply[0] & 1) == 0 || reply[7] != 1 || reply[8] != mouse[8][4] || reply[9] != mouse[8][5])
                throw new InvalidDataException("CX lost a short right click.");
            Send(8, false, false);
            Send(14, false, true);
            Send(14, false, true, turn: true);
            Send(9, false, false, restore: 8);
            if (reply[7] != 0 || (reply[0] & 1) != 0) throw new InvalidDataException("CX replayed a drag.");
            Send(0, false, false);

            if (!mode.Action.Enforce("1")) throw new InvalidDataException("CX rejected action entry before Photo Mode.");
            Send(14, true, true, turn: true);
            enterPhoto();
            Send(15, false, false, restore: 0);
        }
        finally
        {
            _lookArea = default;
            RustHost.UiSetAppFocused(focused);
            WindowInputs.PublishSession(true);
            mode.Right.Release();
            mode.Action.Release();
            MouseLookService.StopStandalone(keys);
        }
        if (MouseLookService.ActionHeld || Crosshair.Visible || RustHost.PointerCaptureStats().Active != 0 ||
            writes != KnobFile.Writes)
            throw new InvalidDataException("CX retained the action camera or wrote private test settings.");
        Console.WriteLine("CX mouse camera hidden=aim,fire-gated self=excluded dialogue=allowed,suppressed,alt,close fractional=clear,pass stale=refused photo=handoff");
        Console.WriteLine("CX mouse active mode=1 hold=relative walk=refused self=hidden alt=release,return focus=release middle=relative right=click,drag restore=once");
    }
}
