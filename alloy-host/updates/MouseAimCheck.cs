using System.Numerics;
using System.Text.Json;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Spellbook;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// The installed Wizard and door supply actual identities and NWN world
// positions. Vary visibility and highlight admission independently. No
// camera action, capture state or target is written by these checks.
internal static unsafe class MouseAimCheck
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Readout
    {
        internal uint Id;
        internal int Count;
        internal long Point;
    }

    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_mouse_aim_read(int generation, long view, uint player, out Readout result);

    private static MouseLookService.WindowAim _current;
    private static int _reads, _fires, _expected;
    private static bool _refuse;

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte Read(MouseLookService.WindowAim* input)
    {
        ++_reads;
        if (input == null || _refuse) return 0;
        *input = _current;
        return 1;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte Fire(int serial, uint id)
    {
        ++_fires;
        return (byte)(_expected > 0 && serial == _expected && id == 0 ? 1 : 0);
    }

    private static void CheckHud(int generation, long view, uint player, DbId camera, Action present)
    {
        var frames = FrameRegistry.Global;
        var post = frames.Names(FramePhase.PostPresent).ToList();
        var hide = CX.Ui.UiKnobs.HideHudCursor;
        bool focused = RustHost.UiAppFocused();
        int writes = KnobFile.Writes;
        if (!KnobFile.Holding || hide.Enforced || hide.V || !GameGate.InGame ||
            post.Count(n => n == "MouseLook.hudCursor") != 1 || post.IndexOf("AimAssist") >= post.IndexOf("MouseLook.hudCursor") ||
            RustHost.cxrs_mouse_hud_register(frames.RustHandle) != 0 ||
            RustHost.cxrs_mouse_hud_inputs(generation, view, player, 2, 0) != 0 ||
            RustHost.cxrs_mouse_hud_inputs(generation, view + 1, player, 0, 0) != 0 ||
            RustHost.cxrs_mouse_hud_hidden(generation + 1, view, player) != -1)
            throw new InvalidDataException("Invalid CX HUD cursor lifetime.");
        void Frame(bool expected)
        {
            if (MouseHudInput.Hidden(generation, view, player) != expected)
                throw new InvalidDataException("CX supplied the previous frame's HUD verdict to the software cursor.");
            present();
            var capture = RustHost.PointerCaptureStats();
            if (MouseHudInput.Hidden(generation, view, player) != expected || (capture.Held != 0) != expected ||
                capture.Active != 0 || MouseLookService.ActionHeld)
                throw new InvalidDataException($"CX HUD cursor expected hidden={expected}, held={capture.Held}, world={GameGate.InWorld}, game={GameGate.InGame}, focus={RustHost.UiAppFocused()}.");
        }
        try
        {
            MouseHudInput.Publish(generation, view, player, camera);
            if (!hide.Enforce("1") || !hide.V)
                throw new InvalidDataException("CX refused the private HUD cursor setting.");
            RustHost.UiSetAppFocused(true);
            WindowInputs.PublishSession(true, hudHidden: true);
            if (RustHost.PointerCaptureStats().Held != 0)
                throw new InvalidDataException("HUD switch took the cursor hold before the CX tick.");
            Frame(true);
            RustHost.UiSetAppFocused(false);
            Frame(false);
            RustHost.UiSetAppFocused(true);
            Frame(true);
            WindowInputs.PublishSession(true, modal: true, hudHidden: true, optionsShown: true);
            Frame(false);
            WindowInputs.PublishSession(true, hudHidden: true);
            Frame(true);
            // Isolate each exclusion through the native input. Publish the
            // actual camera and dialog again before returning the window.
            if (RustHost.cxrs_mouse_hud_inputs(generation, view, player, 0, 1) != 1)
                throw new InvalidDataException("CX refused a native dialog input.");
            Frame(false);
            MouseHudInput.Publish(generation, view, player, camera);
            Frame(true);
            if (RustHost.cxrs_mouse_hud_inputs(generation, view, player, 1, 0) != 1)
                throw new InvalidDataException("CX refused a cutscene input.");
            Frame(false);
            MouseHudInput.Publish(generation, view, player, camera);
            Frame(true);
            WindowInputs.PublishSession(true);
            Frame(false);
        }
        finally
        {
            WindowInputs.PublishSession(true);
            RustHost.UiSetAppFocused(focused);
            hide.Release();
        }
        if (KnobFile.Writes != writes || hide.V || hide.Enforced)
            throw new InvalidDataException("HUD cursor check changed the user settings.");
        Console.WriteLine("CX mouse hudCursor frames=10 beforeDraw=matched hidden=held focus=release options=release dialog=release cutscene=release visible=release stale=refused");
    }

    // Reborrow only a live prompt on release. The native callback completes
    // before the host can execute any gameplay click.
    private static void CheckPrompt(int generation, long view, KeyNames.WindowKeys keys,
        MouseLookService.WindowAction source)
    {
        uint player = source.Player;
        int tab = keys.Code("Tab"), cast = keys.Code("A"), alternate = keys.Code("F5");
        int writes = KnobFile.Writes;
        if (!KnobFile.Holding || TabTarget.Enabled.V || TabTarget.Enabled.Enforced ||
            TabTarget.Cast.Enforced || !RustHost.TargetFireReady || tab <= 0 || cast <= 0 || alternate <= 0)
            throw new InvalidDataException("Invalid private target profile.");

        bool Key(int code, bool down, int serial = 0, bool repeat = false, int focused = 1, int mode = 0, bool dialog = false)
        {
            TabTargetService.WindowKey key = new()
            {
                Code = code, Down = down ? 1 : 0, Repeat = repeat ? 1 : 0,
                Focused = focused, Tab = tab, Serial = serial
            };
            var current = source;
            current.Serial = serial;
            return TabTargetService.KeyStandalone(generation, view, player, key, mode, false, dialog,
                !down && code != 0 && serial > 0 ? &current : null);
        }

        void Open(int serial, bool pending)
        {
            var action = source;
            action.Serial = serial;
            if (!MouseLookService.ActivateStandalone(generation, view, ref action) ||
                (RustHost.TabTargetStats().Pending != 0) != pending ||
                MouseLookService.ActivateStandalone(generation, view, ref action))
                throw new InvalidDataException($"Invalid CX admission or replay for {serial} {RustHost.TabTargetStats().Pending}.");
        }

        var frames = FrameRegistry.Global;
        if (RustHost.cxrs_tab_target_window_start(frames.RustHandle, generation + 1, view, player) != 0)
            throw new InvalidDataException("Foreign TabTarget owner admitted.");
        TabTargetService.BindWindowKeys(keys);
        try
        {
            TabTargetService.StartStandalone(generation, view, player);
            try
            {
                if (RustHost.TabTargetStats().Ready != 1 || TabTargetService.Active ||
                    RustHost.cxrs_tab_target_window_start(frames.RustHandle, generation, view, player) != 0 ||
                    RustHost.cxrs_tab_target_window_stop(generation, view + 1, player) != 0)
                    throw new InvalidDataException("Wrong native targeting owner.");
                Open(1, false);
                if (!TabTarget.Enabled.Enforce("1") || !TabTargetService.Active ||
                    !TabTarget.AllyKey.Enforce("F5") || !TabTarget.Filter.Enforce("1") || !TabTarget.Objects.Enforce("1"))
                    throw new InvalidDataException("Target policy did not reach CX.");
                int before = RustHost.TabTargetStats().Cycles;
                if (Key(tab, true) || Key(tab, true, repeat: true) || RustHost.TabTargetStats().Cycles != before ||
                    Key(tab, false) || RustHost.TabTargetStats().Cycles != before + 1)
                    throw new InvalidDataException("CX failed to forward Tab or cycle once on release.");
                if (!Key(alternate, true) || !Key(alternate, true, repeat: true) ||
                    Key(alternate, false) || RustHost.TabTargetStats().Cycles != before + 2 ||
                    Key(alternate, true, mode: 1) || Key(alternate, false) ||
                    Key(alternate, true, dialog: true) || Key(alternate, false) ||
                    RustHost.TabTargetStats().Cycles != before + 2)
                    throw new InvalidDataException("CX rebound, repeat or keyboard gate failed.");

                if (TabTargetService.Lock != 0 ||
                    !TabTargetService.ResolveTarget(CameraService.App(), source.Hovered, out _).IsNull)
                    throw new InvalidDataException("An installed door unexpectedly resolved through a game address.");
                Console.WriteLine("CX target cycle objects=enabled filter=all hover=door gameObject=absent lock=0");
                Open(2, false);
                if (!TabTarget.Cast.Enforce("2") || RustHost.TabTargetStats().CastMode != 2)
                    throw new InvalidDataException("CX Preview policy refused.");
                Key(cast, true);
                Open(3, true);
                Key(0, false);
                Key(cast, false);
                if (_fires != 0 || RustHost.TabTargetStats().Pending != 0)
                    throw new InvalidDataException("Withdrawn spell retained a preview.");
                Key(cast, true);
                Open(4, true);
                Key(0, false, 4, focused: 0);
                Key(cast, false, 4);
                if (_fires != 0 || RustHost.TabTargetStats().Pending != 0)
                    throw new InvalidDataException("Focus loss kept a pending spell.");

                Key(cast, true);
                TabTarget.Enabled.Release();
                if (TabTargetService.Active || Key(cast, false) || !TabTarget.Enabled.Enforce("1"))
                    throw new InvalidDataException("CX did not retire an inactive release.");
                Open(5, false);
                Key(cast, true);
                Open(6, true);
                var stale = new TabTargetService.WindowKey { Code = cast, Focused = 1, Tab = tab, Serial = 5 };
                var old = source;
                old.Serial = 5;
                if (RustHost.cxrs_tab_target_window_key(generation, view, player, stale, 0, 0, 0, &old) != -1 ||
                    RustHost.TabTargetStats().Pending != 1)
                    throw new InvalidDataException("An old release changed the active preview.");
                stale.Serial = 6;
                if (RustHost.cxrs_tab_target_window_key(generation, view, player, stale, 0, 0, 0, &old) != -1 ||
                    RustHost.TabTargetStats().Pending != 0 || _fires != 0)
                    throw new InvalidDataException("Malformed release retained its pending action.");
                Key(cast, true);
                Open(7, true);
                _expected = 7;
                Key(cast, false, 7);
                Key(cast, false, 7);
                var result = RustHost.TabTargetStats();
                if (_fires != 1 || result.Pending != 0 || result.CursorFires != 1 ||
                    result.LockFires != 0 || result.ReleaseFires != 1)
                    throw new InvalidDataException("CX did not release exactly one cursor action.");
                Key(cast, true);
                Open(8, true);
            }
            finally
            {
                _expected = 0;
                TabTargetService.StopStandalone(generation, view, player);
            }
        }
        finally
        {
            TabTargetService.ReleaseWindowKeys(keys);
            TabTarget.Objects.Release();
            TabTarget.Filter.Release();
            TabTarget.AllyKey.Release();
            TabTarget.Cast.Release();
            TabTarget.Enabled.Release();
        }
        var retired = RustHost.TabTargetStats();
        if (retired.Ready != 0 || retired.Pending != 0 || retired.Lock != 0 || _fires != 1 ||
            KnobFile.Writes != writes || MouseLookService.ActivateStandalone(generation, view, ref source))
            throw new InvalidDataException("CX retained a retired owner, action or key.");
        _fires = 0;
        Console.WriteLine("CX target prompt spell=14 owner=exact tap=release repeat=held keyboard=blocked dialog=blocked inactive=retired stale=refused malformed=retired withdrawal=quiet focus=quiet cursor=once pending=retired");
    }

    internal static void Run(DbId camera, DbId scene, Action present, HookService hooks, KeyNames.WindowKeys keys)
    {
        var wizard = SpellSnapshotCheck.Wizard(out uint id, out _);
        uint player = wizard.PlayerOid;
        var door = wizard.Lookup!(id) ?? throw new InvalidDataException("Missing installed door.");
        var self = wizard.Lookup!(player) ?? throw new InvalidDataException("Missing installed Wizard.");
        long view = long.Parse(Environment.GetEnvironmentVariable("NWNANALOG_TARGET_VIEW")!);
        const int generation = 1;
        var frames = FrameRegistry.Global;
        if (!GameGate.InGame || MouseLookService.ActionHeld || RustHost.AimAssistReady || _fires != 0 ||
            frames.Names(FramePhase.PostPresent).Count(n => n == "AimAssist") != 1 ||
            RustHost.cxrs_mouse_aim_register(frames.RustHandle) != 0 ||
            RustHost.cxrs_mouse_aim_bind(frames.RustHandle, generation, view, player, &Read) != 0)
            throw new InvalidDataException("Invalid initial native aim lifetime.");

        void Refused(int owner)
        {
            if (cxrs_mouse_aim_read(owner, view, player, out _) != 0)
                throw new InvalidDataException("Invalid aim read succeeded.");
        }

        void Check(uint expected)
        {
            int before = _reads;
            if (cxrs_mouse_aim_read(generation, view, player, out var result) != 1 ||
                _reads != before + 1 || result.Id != expected || result.Count != _current.Count ||
                (expected == 0) != (result.Point == -1) || RustHost.AimAssistTarget != 0)
                throw new InvalidDataException($"Aim scan expected {expected}, received {result.Id} of {result.Count} at {result.Point}.");
            if (expected != 0 && ((int)(result.Point >> 32) != _current.WindowWidth / 2 ||
                                  (int)result.Point != _current.WindowHeight / 2))
                throw new InvalidDataException("CX lost the native viewport centre.");
        }

        int start = _reads;
        Refused(generation);
        MouseLookService.BindWindowTarget(generation, view, player, &Fire);
        try
        {
            MouseLookService.BindWindowAim(generation, view, player, &Read);
            // The stock service still needs the executable's object API even
            // with the real action owner, aim reader and module active.
            if (!RustHost.TargetFireReady || !RustHost.AimAssistReady ||
                RustHost.TabTargetInit(hooks) || RustHost.TabTargetStats().Ready != 0 ||
                TabTargetService.Lock != 0 || TabTargetService.Active)
                throw new InvalidDataException("Unexpected original target admission with a standalone mouse.");
            Console.WriteLine("CX target stock mouse=live aim=live tab=refused lock=0");
            CheckHud(generation, view, player, camera, present);
            if (!RustHost.AimAssistReady || RustHost.MouseLookReport().AssistReady != 1 ||
                RustHost.cxrs_mouse_aim_bind(frames.RustHandle, generation, view, player, &Read) != 0)
                throw new InvalidDataException("Invalid active aim owner.");
            Refused(generation + 1);
            present();
            if (_reads != start || MouseLookService.ActionHeld || RustHost.AimAssistTarget != 0)
                throw new InvalidDataException("Inactive action camera read the area.");

            var eye = DbCamera.PosOf(camera);
            var rot = DbCamera.RotOf(camera);
            try
            {
                // Look straight down at the door for the read-only query.
                // Restore the camera before running another frame.
                DbCamera.SetOrientation(camera, Quaternion.Identity);
                DbCamera.SetPosition(camera, door.Position + Vector3.UnitZ * 6);
                MouseLookService.WindowObject* rows = stackalloc MouseLookService.WindowObject[2];
                rows[0] = new() { Id = player, Kind = self.Type, Pos = self.Position, Visible = 1, Highlightable = 1 };
                rows[1] = new() { Id = id, Kind = door.Type, Pos = door.Position, Visible = 1, Highlightable = 1 };
                _current = MouseAimInput.Read(camera, scene, player, rows, 2);
                Check(id);
                using var spells = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
                var spell = spells.RootElement.GetProperty("mouseActions").EnumerateArray().First(p => p[0].GetInt32() == 14);
                int[] values = spell[1].Deserialize<int[]>()!;
                StandaloneSpellCatalog.Bind(wizard);
                try
                {
                    fixed (int* pairs = values)
                    {
                        var action = MouseLookService.WindowAction.Borrow(1, player, id, door.Type,
                            spell[0].GetInt32(), pairs, values.Length, wizard);
                        if (MouseLookService.ActivateStandalone(generation, view, ref action) || _fires != 0 ||
                            RustHost.TabTargetStats().Pending != 0)
                            throw new InvalidDataException("An unbound target consumed the installed door prompt.");
                        Console.WriteLine("CX target action spell=14 hover=door tab=unbound activation=refused fires=0");
                        CheckPrompt(generation, view, keys, action);
                    }
                }
                finally { StandaloneSpellCatalog.Release(wizard); }
                rows[1].Highlightable = 0;
                Check(0);
                rows[1].Highlightable = 1;
                rows[1].Visible = 0;
                Check(0);
                rows[1].Visible = 1;
                Check(id);
                rows[1] = new() { Id = id };
                Check(0);
                DbCamera.SetPosition(camera, self.Position + Vector3.UnitZ * 6);
                _current = MouseAimInput.Read(camera, scene, player, rows, 1);
                Check(0);
                _current = MouseAimInput.Read(camera, scene, player, null, 0);
                Check(0);
                _current.Player = id;
                Refused(generation);
                _current.Player = player;
                _refuse = true;
                Refused(generation);
            }
            finally
            {
                _current = default;
                _refuse = false;
                DbCamera.SetPosition(camera, eye);
                DbCamera.SetOrientation(camera, rot);
            }
        }
        finally { MouseLookService.ReleaseWindowTarget(generation, view, player); }
        Refused(generation);
        if (RustHost.cxrs_mouse_hud_hidden(generation, view, player) != -1 ||
            RustHost.cxrs_mouse_hud_inputs(generation, view, player, 0, 0) != 0 ||
            RustHost.PointerCaptureStats().Held != 0 ||
            _reads != start + 9 || _fires != 0 || RustHost.AimAssistReady || RustHost.TargetFireReady ||
            RustHost.AimAssistTarget != 0 || RustHost.MouseLookReport().AssistReady != 0)
            throw new InvalidDataException("CX kept a withdrawn aim reader or result.");
        Console.WriteLine("CX mouse aim scan=door hidden=excluded highlight=required withdrawn=excluded self=excluded idle=quiet release=clean");
    }
}