using System.Numerics;
using System.Text.Json;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Spellbook;
using NWNAnalog.AlloyHost;
using unsafe TargetLabel = delegate* unmanaged[Cdecl]<ulong*, int, byte*, nuint, void>;

namespace NWNAnalog.Upgrade;

// The installed Wizard and door supply actual identities and NWN world
// positions. Vary visibility and highlight admission independently. No
// capture state or target is written by these checks.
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
        return (byte)(_expected > 0 && serial == _expected && id == _expectedTarget ? 1 : 0);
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
    private static TabTargetService.WindowArea _area;
    private static uint _expectedTarget;
    private static int _scans, _lookups;
    private static long _renewOnLookup;
    private static byte _state;
    private static uint _aiTarget;
    private static TargetMouseInput? _mouse, _highlight, _off, _released;
    private static Vector3 _rgb;
    private static int _actorReads, _overs, _offs, _colours, _releases;
    private static Exception? _mouseError;
    private static JsonElement _queueRows, _queueLabels;
    private static int _queueReads, _queueCalls;
    private static bool _acceptCancel;
    private static TargetQueueButton _cancel;
    private static Exception? _queueError;

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int ReadQueue(TargetQueueButton* rows, int capacity, ulong* context, TargetLabel label)
    {
        if (_queueRows.ValueKind == JsonValueKind.Undefined) return 0;
        try
        {
            ++_queueReads;
            int index = 0;
            foreach (var name in _queueLabels.EnumerateArray())
            {
                byte[] bytes = System.Text.Encoding.UTF8.GetBytes(name.GetString()!);
                fixed (byte* ptr = bytes) label(context, index++, ptr, (nuint)bytes.Length);
            }
            int count = 0;
            foreach (var row in _queueRows.EnumerateArray())
            {
                if (count == capacity) break;
                rows[count++] = new TargetQueueButton
                {
                    Action = row.GetProperty("action").GetUInt16(),
                    Group = row.GetProperty("group").GetUInt16(),
                    Target = row.GetProperty("targetId").GetUInt32(),
                    Serial = row.GetProperty("widgetSerial").GetInt64()
                };
            }
            return count;
        }
        catch (Exception error) { _queueError = error; return -1; }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int Cancel(int action, int group, uint target, long serial)
    {
        ++_queueCalls;
        if ((uint)action > ushort.MaxValue || (uint)group > ushort.MaxValue || serial < 0) return -1;
        _cancel = new TargetQueueButton
        {
            Action = (ushort)action, Group = (ushort)group, Target = target, Serial = serial
        };
        return _acceptCancel ? 1 : 0;
    }

    private static TargetMouseInput? _attack, _accepted;
    private static int _attackCalls;

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int Attack(uint id, long native, long known)
    {
        ++_attackCalls;
        _attack = new TargetMouseInput(id, native, known);
        return _attack == _accepted ? 1 : 0;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static int Actor(byte* state, uint* target)
    {
        if (state == null || target == null || _area.Objects == null) return -1;
        ++_actorReads;
        *state = _state;
        *target = _aiTarget;
        return 1;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte Highlight(uint id, long native, long known, float* rgb)
    {
        var row = new TargetMouseInput(id, native, known);
        if (rgb == null)
        {
            _released = row;
            if (_highlight == row) _highlight = null;
            ++_releases;
        }
        else
        {
            _highlight = row;
            _rgb = new(rgb[0], rgb[1], rgb[2]);
            ++_colours;
        }
        return 1;
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte Mouse(uint id, long native, long known, byte over)
    {
        try
        {
            TargetMouseInput.Write(ref _mouse, id, native, known, over);
            if (over == 0)
            {
                ++_offs;
                _off = new(id, native, known);
            }
            else ++_overs;
            return 1;
        }
        catch (Exception error)
        {
            _mouseError = error;
            return 0;
        }
    }

    private static void Sample(JsonElement sample)
    {
        _state = sample.GetProperty("state").GetByte();
        _aiTarget = sample.GetProperty("aiTarget").GetUInt32();
    }

    private static Vector3 Rgb(JsonElement rgb) =>
        new(rgb[0].GetSingle(), rgb[1].GetSingle(), rgb[2].GetSingle());


    [UnmanagedCallersOnly(CallConvs = [typeof(System.Runtime.CompilerServices.CallConvCdecl)])]
    private static byte ReadArea(uint id, TabTargetService.WindowArea* result)
    {
        if (result == null || _area.Objects == null ||
            (id != 0 && id != _area.Player &&
                (_area.Count < 2 || id != _area.Objects[1].Id) &&
                (_area.Count < 3 || id != _area.Objects[2].Id) &&
                (_area.Count < 4 || id != _area.Objects[3].Id))) return 0;
        if (_renewOnLookup != 0 && id == _area.Objects[1].Id)
        {
            _area.Objects[1].KnownLifetime = _renewOnLookup;
            _renewOnLookup = 0;
        }
        *result = _area;
        if (id == 0) ++_scans;
        else ++_lookups;
        return 1;
    }

    private static TabTargetService.WindowObject Creature(JsonElement actor, JsonElement fields, JsonElement colour)
    {
        var pos = actor.GetProperty("position");
        return new()
        {
            Id = actor.GetProperty("id").GetUInt32(), Kind = actor.GetProperty("kind").GetInt32(),
            Pos = new(pos.GetProperty("x").GetSingle(), pos.GetProperty("y").GetSingle(), pos.GetProperty("z").GetSingle()),
            Visible = 1, Highlightable = 1, Colour = Rgb(colour),
            NativeLifetime = actor.GetProperty("nativeLifetime").GetInt64(),
            KnownLifetime = actor.GetProperty("clientKnownLifetime").GetInt64(),
            AiFlags = fields.GetProperty("field8D4").GetInt32(),
            Attitude = fields.GetProperty("reaction").GetInt32(),
            Combat = fields.GetProperty("field700").GetInt32()
        };
    }

    private static void CheckArea(int generation, long view, KeyNames.WindowKeys keys,
        MouseLookService.WindowAction source, DbId camera, DbId scene, Action present, bool reentry, ExtenderLog log, SeamRegistry registry)
    {
        using var data = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var record = data.RootElement.EnumerateArray().Single(p => p.TryGetProperty("withdrawn", out _));
        var identities = record.GetProperty("targetObjects");
        var sameDoor = record.GetProperty("targetRenewed");
        using var raw = JsonDocument.Parse(File.ReadAllBytes(
            Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".target-colours"));
        var colours = raw.RootElement;
        var slots = colours.GetProperty(reentry ? "changed" : "colours");
        if (slots.GetArrayLength() != 5) throw new InvalidDataException("Missing installed highlight palette.");
        for (int i = 0; i < 15; ++i) _area.Colours[i] = slots[i / 3][i % 3].GetSingle();
        var rows = stackalloc TabTargetService.WindowObject[4];
        for (int i = 0; i < 2; ++i)
        {
            var identity = identities[i];
            var original = _current.Objects[i];
            if (identity.GetProperty("id").GetUInt32() != original.Id)
                throw new InvalidDataException("Wizard or door belongs to another session.");
            rows[i] = new()
            {
                Id = original.Id, Kind = original.Kind, Visible = original.Visible,
                Highlightable = original.Highlightable, Pos = original.Pos,
                Colour = Rgb(colours.GetProperty(i == 0 ? "player" : "door")),
                NativeLifetime = identity.GetProperty("nativeLifetime").GetInt64(),
                KnownLifetime = identity.GetProperty("clientKnownLifetime").GetInt64()
            };
        }
        var actor = identities[0].GetProperty("replicated");
        rows[0].Combat = actor.GetProperty("field700").GetInt32();
        if (actor.TryGetProperty("field8D4", out var flags)) rows[0].AiFlags = flags.GetInt32();
        var target = record.GetProperty("targetPlaceable");
        var pos = target.GetProperty("position");
        rows[2] = new()
        {
            Id = target.GetProperty("id").GetUInt32(), Kind = target.GetProperty("kind").GetInt32(),
            Pos = new(pos.GetProperty("x").GetSingle(), pos.GetProperty("y").GetSingle(), pos.GetProperty("z").GetSingle()),
            Visible = 1, Highlightable = 1, Colour = Rgb(colours.GetProperty("placeable")),
            NativeLifetime = target.GetProperty("nativeLifetime").GetInt64(),
            KnownLifetime = target.GetProperty("clientKnownLifetime").GetInt64()
        };
        var member = record.GetProperty("targetMember");
        rows[3] = Creature(member, member.GetProperty("replicated"), colours.GetProperty("member"));
        var samples = record.GetProperty("mouseFeedback").GetProperty("queue").GetProperty("samples");
        if (samples[1].GetProperty("aiTarget").GetUInt32() != rows[2].Id ||
            rows[1].Colour.X >= 0 || rows[2].Colour.X >= 0)
            throw new InvalidDataException("Recheck installed target and raw palette evidence.");
        Sample(samples[0]);
        long known = sameDoor.GetProperty("clientKnownLifetime").GetInt64();
        if (sameDoor.GetProperty("id").GetUInt32() != rows[1].Id ||
            sameDoor.GetProperty("nativeLifetime").GetInt64() != rows[1].NativeLifetime ||
            known == rows[1].KnownLifetime)
            throw new InvalidDataException("Installed door was not redisclosed.");

        _scans = _lookups = 0;
        TargetAreaInput.SetView(ref _area, camera, scene, source.Player);
        _area.Count = 2;
        _area.Objects = rows;
        try { CheckPrompt(generation, view, keys, source, known, present, reentry, camera, scene, samples, slots, colours,
            member.GetProperty("retiredReaction").GetInt32(), member.GetProperty("queue"), record.GetProperty("targetGuard"), log, registry, record.GetProperty("cameraActor")); }
        finally
        {
            DbCamera.SetPosition(camera, rows[1].Pos + Vector3.UnitZ * 6);
            _area = default;
            _renewOnLookup = 0;
        }
    }

    private static void CheckPrompt(int generation, long view, KeyNames.WindowKeys keys,
        MouseLookService.WindowAction source, long renewed, Action present, bool reentry,
        DbId camera, DbId scene, JsonElement samples, JsonElement slots, JsonElement colours, int retiredReaction, JsonElement queue,
        JsonElement guard, ExtenderLog log, SeamRegistry registry, JsonElement actor)
    {
        uint player = source.Player;
        int tab = keys.Code("Tab"), cast = keys.Code("A"), alternate = keys.Code("F5");
        int writes = KnobFile.Writes;
        if (!KnobFile.Holding || TabTarget.Enabled.V || TabTarget.Enabled.Enforced ||
            TabTarget.Cast.Enforced || !RustHost.TargetFireReady || tab <= 0 || cast <= 0 || alternate <= 0)
            throw new InvalidDataException("Invalid private target profile.");

        bool Key(int code, bool down, int serial = 0, bool repeat = false, int focused = 1, int mode = 0, bool dialog = false, bool shift = false)
        {
            TabTargetService.WindowKey key = new()
            {
                Code = code, Down = down ? 1 : 0, Repeat = repeat ? 1 : 0,
                Focused = focused, Tab = tab, Serial = serial, Shift = shift ? 1 : 0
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
        if (RustHost.cxrs_tab_target_window_start(frames.RustHandle, generation + 1, view, player, &ReadArea, &Actor, &Highlight, &Mouse, &Attack, &ReadQueue, &Cancel) != 0 ||
            RustHost.cxrs_tab_target_window_start(frames.RustHandle, generation, view, player, &ReadArea, &Actor, &Highlight, &Mouse, null, &ReadQueue, &Cancel) != 0 ||
            RustHost.cxrs_tab_target_window_start(frames.RustHandle, generation, view, player, &ReadArea, &Actor, &Highlight, &Mouse, &Attack, null, &Cancel) != 0 ||
            RustHost.cxrs_tab_target_window_start(frames.RustHandle, generation, view, player, &ReadArea, &Actor, &Highlight, &Mouse, &Attack, &ReadQueue, null) != 0)
            throw new InvalidDataException("Foreign TabTarget owner admitted.");
        TabTargetService.BindWindowKeys(keys);
        try
        {
            TabTargetService.StartStandalone(generation, view, player, &ReadArea, &Actor, &Highlight, &Mouse, &Attack, &ReadQueue, &Cancel);
            try
            {
                if (RustHost.TabTargetStats().Ready != 1 || TabTargetService.Active ||
                    RustHost.cxrs_tab_target_window_start(frames.RustHandle, generation, view, player, &ReadArea, &Actor, &Highlight, &Mouse, &Attack, &ReadQueue, &Cancel) != 0 ||
                    RustHost.cxrs_tab_target_window_stop(generation, view + 1, player) != 0)
                    throw new InvalidDataException("Wrong native targeting owner.");
                Open(1, false);
                if (!TabTarget.Enabled.Enforce("1") || !TabTargetService.Active ||
                    !TabTarget.AllyKey.Enforce("F5") || !TabTarget.Filter.Enforce("1") || TabTarget.Objects.V)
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
                if (_scans < 2) throw new InvalidDataException("CX did not query the installed area.");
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
                if (!TabTarget.Objects.Enforce("1"))
                    throw new InvalidDataException("CX object targeting policy refused.");
                var interact = new CX.Services.Interact.InteractEngineWorld(new InteractPressCheck());
                void Cycle(uint expected, bool reverse = false)
                {
                    int scans = _scans, cycles = RustHost.TabTargetStats().Cycles;
                    if (Key(tab, true, shift: reverse) || Key(tab, false) || RustHost.TabTargetStats().Cycles != cycles + 1 ||
                        _scans != scans + 1 || TabTargetService.Lock != expected ||
                        interact.Lock != (expected == 0 ? CX.Services.Chat.Core.TypingSignal.ObjectInvalid : expected))
                        throw new InvalidDataException($"CX area cycle expected {expected}, found {TabTargetService.Lock}, scans {_scans - scans}.");
                }
                _area.Objects[1].Visible = 0;
                Cycle(0);
                _area.Objects[1].Visible = 1;
                _area.Objects[1].Highlightable = 0;
                Cycle(0);
                _area.Objects[1].Highlightable = 1;
                Cycle(source.Hovered);
                if (RustHost.TabTargetStats().Aim != 1 || _lookups == 0)
                    throw new InvalidDataException("CX did not request turn-once mode for the door.");
                void Follow(int index, bool locked)
                {
                    int reads = _lookups;
                    LiveArea.CheckTargetCamera(registry, camera, scene, actor, in _area, index, locked);
                    if (_lookups <= reads)
                        throw new InvalidDataException("CX followed a cached target without resolving it.");
                }
                Follow(1, false);
                _expected = 8;
                _expectedTarget = source.Hovered;
                TabTarget.Cast.Release();
                Open(8, false);
                if (RustHost.TabTargetStats().LockFires != 1 || _fires != 2)
                    throw new InvalidDataException("CX did not fire Quick at the lock.");
                int priorCycles = RustHost.TabTargetStats().Cycles;
                if (Key(tab, true)) throw new InvalidDataException("Tab was swallowed before Quick.");
                Open(9, false);
                if (Key(tab, false) || _fires != 2 || RustHost.TabTargetStats().Cycles != priorCycles ||
                    TabTargetService.Lock != source.Hovered)
                    throw new InvalidDataException("Holding Tab did not defer Quick to manual input.");
                if (!TabTarget.Cast.Enforce("0") || !Key(alternate, true))
                    throw new InvalidDataException("The remapped ally key was unavailable.");
                _expected = 10;
                Open(10, false);
                if (Key(alternate, false) || _fires != 3 || RustHost.TabTargetStats().LockFires != 2 ||
                    RustHost.TabTargetStats().Cycles != priorCycles || TabTargetService.Lock != source.Hovered)
                    throw new InvalidDataException("Holding the ally key did not trigger Quick once without cycling.");
                if (Key(tab, true) || Key(0, false, focused: 0))
                    throw new InvalidDataException("Focus withdrawal consumed Tab.");
                Open(11, false);
                if (Key(tab, false) || _fires != 3 || RustHost.TabTargetStats().Cycles != priorCycles ||
                    TabTargetService.Lock != source.Hovered)
                    throw new InvalidDataException("The old selection hold survived focus loss.");
                if (!TabTarget.Cast.Enforce("2") || Key(tab, true) || Key(cast, true))
                    throw new InvalidDataException("CX refused the held Preview input.");
                Open(12, false);
                if (Key(cast, false, 12) || Key(tab, false) || _fires != 3 ||
                    RustHost.TabTargetStats().Cycles != priorCycles || TabTargetService.Lock != source.Hovered)
                    throw new InvalidDataException("Holding Tab during Preview armed a release or cycled the lock.");
                TabTarget.Cast.Release();
                TargetMouseInput Identity(int index)
                {
                    var row = _area.Objects[index];
                    return new(row.Id, row.NativeLifetime, row.KnownLifetime);
                }
                void LockedFrame(int index, int slot)
                {
                    var exact = Identity(index);
                    int beforeReads = _scans, beforeTarget = _lookups, beforeActor = _actorReads;
                    int over = _overs, highlights = _colours;
                    present();
                    if (_mouseError != null || _scans != beforeReads + 1 || _lookups != beforeTarget ||
                        _actorReads != beforeActor + 1 || _overs != over + 1 || _colours != highlights + 1 ||
                        TabTargetService.Lock != exact.Id || _mouse != exact || _highlight != exact ||
                        _rgb != Rgb(slots[slot]))
                        throw new InvalidDataException($"CX frame {exact.Id} lock {TabTargetService.Lock}, scans {_scans - beforeReads}, reads {_lookups - beforeTarget}, actor {_actorReads - beforeActor}, mouse {_mouse}, highlight {_highlight}, RGB {_rgb}.", _mouseError);
                }
                void Released(TargetMouseInput prior, int offs, int releases)
                {
                    if (_mouseError != null || _off != prior || _released != prior || _offs != offs + 1 ||
                        _releases != releases + 1 || _mouse != null || _highlight != null ||
                        TabTargetService.Lock != 0 || RustHost.TabTargetStats().Aim != 0)
                        throw new InvalidDataException($"CX failed to retire {prior} once, mouse {_offs - offs}, highlight {_releases - releases}, lock {TabTargetService.Lock}.", _mouseError);
                }
                void LookAt(int index)
                {
                    DbCamera.SetPosition(camera, _area.Objects[index].Pos + Vector3.UnitZ * 6);
                    TargetAreaInput.SetView(ref _area, camera, scene, player);
                }
                void FollowAttack()
                {
                    _area.Count = 3;
                    LookAt(2);
                    int follows = RustHost.TabTargetStats().AutoRetargets;
                    Sample(samples[1]);
                    LockedFrame(2, 3);
                    Sample(samples[2]);
                    LockedFrame(2, 3);
                    if (RustHost.TabTargetStats().AutoRetargets != follows + 1)
                        throw new InvalidDataException("CX did not follow a changed AI target exactly once.");
                }
                LockedFrame(1, 4);
                var originalDoor = Identity(1);
                int offs = _offs, releases = _releases;
                if (reentry)
                {
                    // On the second visit the same real disclosure transition
                    // falls between the ordered scan and the targeted lookup.
                    int release = keys.Code(TabTarget.ClearKey.V);
                    if (!Key(release, true) || Key(release, false) || TabTargetService.Lock != 0)
                        throw new InvalidDataException("Could not release the first CX door.");
                    Released(originalDoor, offs, releases);
                    FollowAttack();
                    var previous = Identity(2);
                    offs = _offs;
                    releases = _releases;
                    LookAt(1);
                    _area.Objects[2].Highlightable = 0;
                    _renewOnLookup = renewed;
                    Cycle(0);
                    if (_renewOnLookup != 0) throw new InvalidDataException("No CX disclosure read.");
                    Released(previous, offs, releases);
                    Sample(samples[3]);
                    _area.Objects[2].Highlightable = 1;
                    _area.Count = 2;
                    present();
                    Released(previous, offs, releases);
                    Console.WriteLine("CX target replacement old=placeable next=renewed-door off=once inherited=false");
                    Console.WriteLine("CX target renewal during=acquisition inherited=false");
                }
                else
                {
                    _area.Objects[1].KnownLifetime = renewed;
                    present();
                    Released(originalDoor, offs, releases);
                    Console.WriteLine("CX target renewal during=lock inherited=false");
                }
                if (TabTargetService.Lock != 0 || RustHost.TabTargetStats().Aim != 0 ||
                    interact.Lock != CX.Services.Chat.Core.TypingSignal.ObjectInvalid)
                    throw new InvalidDataException("The old lock transferred to a new disclosure.");
                Cycle(source.Hovered);
                int clear = keys.Code(TabTarget.ClearKey.V);
                if (!Key(clear, true) || Key(clear, false) || TabTargetService.Lock != 0 ||
                    !TabTarget.Cast.Enforce("2"))
                    throw new InvalidDataException("CX refused to release the renewed lock.");
                Console.WriteLine("CX target area objects=required hidden=excluded highlight=required lock=door aim=once interact=matched fire=lock renewed=cleared reacquired=door clear=key");
                Cycle(source.Hovered);
                var currentDoor = Identity(1);
                uint area = queue.GetProperty("withdrawn").GetProperty("playerAreaId").GetUInt32();
                using (var frame = new TargetFrameCheck.LockFrame(log, area, _area.Objects[1], () => _highlight))
                {
                    LockedFrame(1, 4);
                    LockedFrame(1, 4);
                    frame.CheckDraw();
                    frame.BeginDrag();
                    TargetMouseInput.Write(ref _mouse, originalDoor.Id, originalDoor.Native, originalDoor.Known, 0);
                    if (_mouse != currentDoor) throw new InvalidDataException("Late MouseOff retired the renewed door.");
                    offs = _offs;
                    releases = _releases;
                    _area.Count = 1;
                    frame.Withdraw();
                    present();
                    Released(currentDoor, offs, releases);
                    present();
                    Released(currentDoor, offs, releases);
                    frame.CheckHidden();
                }
                Console.WriteLine("CX target window door=renewed name=drawn hit=current withdrawal=immediate released=clean");

                FollowAttack();
                var priorTarget = Identity(2);
                offs = _offs;
                releases = _releases;
                if (!Key(clear, true) || Key(clear, false))
                    throw new InvalidDataException("CX did not clear the automatic target.");
                present();
                Released(priorTarget, offs, releases);
                Sample(samples[3]);
                present();
                Released(priorTarget, offs, releases);
                LookAt(1);
                _area.Count = 2;
                Console.WriteLine("CX target frame door=retained palette=door+placeable actor=followed repeat=stable clear=preserved withdrawal=once");
                // The public verdict is a pure decision. It cannot stand in for
                // the original default-action handler or own a target.
                int clicks = RustHost.TabTargetStats().Clicks;
                var decision = TabTargetCore.Click((byte)_area.Objects[1].Kind, false, false, false,
                    (TabTargetCore.TargetFilter)TabTarget.Filter.V, TabTarget.Objects.V,
                    TabTargetService.Lock == currentDoor.Id, false, MouseLookService.ActionHeld, TabTarget.ClickAttack.V);
                if (decision != TabTargetCore.ClickVerdict.LockOnly || TabTargetService.Lock != 0 ||
                    RustHost.TabTargetStats().Clicks != clicks)
                    throw new InvalidDataException("Recheck CX public click ownership.");
                Console.WriteLine("CX target click verdict=LockOnly lock=0 clicks=unchanged");
                bool Click(TargetMouseInput target, int portrait = 0, int ctrl = 0) =>
                    TabTargetService.ClickStandalone(generation, view, player, target.Id,
                        target.Native, target.Known, portrait, ctrl);
                int Raw(long owner, TargetMouseInput target, byte portrait, byte ctrl) =>
                    RustHost.cxrs_tab_target_window_click(generation, owner, player,
                        target.Id, target.Native, target.Known, portrait, ctrl);
                if (Raw(view + 1, currentDoor, 0, 0) != -1 || Raw(view, originalDoor, 0, 0) != -1 ||
                    Raw(view, currentDoor, 2, 0) != -1 || Raw(view, currentDoor, 0, 2) != -1 ||
                    Click(Identity(0)) || Click(Identity(0), 1) || TabTargetService.Lock != 0)
                    throw new InvalidDataException("Stale, malformed or self click changed CX ownership.");
                if (!TabTarget.Objects.Enforce("0") || Click(currentDoor) || TabTargetService.Lock != 0 ||
                    !TabTarget.Objects.Enforce("1") || !Click(currentDoor) ||
                    TabTargetService.Lock != currentDoor.Id || Click(currentDoor) ||
                    RustHost.TabTargetStats().Clicks != clicks + 1)
                    throw new InvalidDataException("CX did not consume only the first admitted door click.");
                LockedFrame(1, 4);
                Console.WriteLine("CX target world self=pass objects=required stale=refused first=lock second=pass");
                if (!TabTarget.AttackKey.Enforce("F6"))
                    throw new InvalidDataException("CX refused attack key binding.");
                int attack = keys.Code(TabTarget.AttackKey.V);
                int attacks = RustHost.TabTargetStats().AttackKeys;
                _accepted = originalDoor;
                if (attack <= 0 || !Key(attack, true) || Key(attack, false) ||
                    _attackCalls != 1 || _attack != currentDoor ||
                    RustHost.TabTargetStats().AttackKeys != attacks || TabTargetService.Lock != currentDoor.Id)
                    throw new InvalidDataException("CX credited a refused attack or used the expired disclosure.");
                _accepted = currentDoor;
                if (!Key(attack, true) || Key(attack, true, repeat: true) || Key(attack, false) ||
                    _attackCalls != 2 || _attack is not { } received || received != currentDoor ||
                    RustHost.TabTargetStats().AttackKeys != attacks + 1 || TabTargetService.Lock != currentDoor.Id)
                    throw new InvalidDataException("CX did not dispatch one attack on the renewed door.");
                var caster = StandaloneSpellCatalog.Owner ?? throw new InvalidDataException("Missing installed caster.");
                var targetSnapshot = new SpellbookSnapshot();
                if (caster.HasTargetOwner != null || !SpellbookNative.FillSnapshot(targetSnapshot) || targetSnapshot.Target.Valid)
                    throw new InvalidDataException("An unbound spellbook borrowed the live lock.");
                caster.HasTargetOwner = input => input.PlayerOid == player && RustHost.TabTargetStats().Ready != 0;
                if (!SpellbookNative.FillSnapshot(targetSnapshot) || targetSnapshot.Target.Oid != currentDoor.Id ||
                    targetSnapshot.Target.Kind != SpellTargetKind.Door ||
                    !SpellbookNative.FillSnapshot(targetSnapshot, player) || targetSnapshot.Target.Kind != SpellTargetKind.Self ||
                    !SpellbookNative.FillSnapshot(targetSnapshot) || targetSnapshot.Target.Oid != currentDoor.Id)
                    throw new InvalidDataException("Lost the CX lock or the latched spell target.");
                if (reentry)
                {
                    using var frame = new TargetFrameCheck.LockFrame(log, area, _area.Objects[1], () => _highlight);
                    LockedFrame(1, 4);
                    frame.CheckDraw();
                    frame.Close();
                    present();
                    frame.CheckHidden();
                    Console.WriteLine("CX target window close=owned lock=cleared grab=released");
                }
                else if (!Key(clear, true) || Key(clear, false) || TabTargetService.Lock != 0)
                    throw new InvalidDataException("Could not release CX world click.");
                if (caster.Lock != 0 || !SpellbookNative.FillSnapshot(targetSnapshot) || targetSnapshot.Target.Valid)
                    throw new InvalidDataException("The spellbook retained a cleared lock between input updates.");
                caster.HasTargetOwner = null;
                Console.WriteLine("CX target spell current=lock latch=self owner=required release=immediate");
                _area.Count = 4;
                var friend = Identity(3);
                if (!TabTarget.Range.Enforce("50"))
                    throw new InvalidDataException("The installed selection range was refused.");
                // Frame all three disclosed candidates. Feed Shift at press only.
                DbCamera.SetPosition(camera, _area.Objects[2].Pos + Vector3.UnitZ * 80);
                TargetAreaInput.SetView(ref _area, camera, scene, player);
                Cycle(Identity(2).Id);
                Cycle(currentDoor.Id);
                Cycle(Identity(2).Id, reverse: true);
                Cycle(friend.Id, reverse: true);
                int cameraLock = keys.Code(TabTarget.LockKey.V);
                if (!Key(cameraLock, true) || Key(cameraLock, false) || !TabTargetService.LockedOn ||
                    TabTargetService.Lock != friend.Id)
                    throw new InvalidDataException("CX did not lock the camera on the associate.");
                Follow(3, true);
                if (!Key(cameraLock, true) || Key(cameraLock, false) ||
                    TabTargetService.LockedOn || TabTargetService.Lock != friend.Id ||
                    !Key(clear, true) || Key(clear, false) || TabTargetService.Lock != 0)
                    throw new InvalidDataException("CX camera lock changed selection or failed to release.");
                TabTarget.Range.Release();
                LookAt(1);
                Console.WriteLine("CX target selection tab=manual ally=quick focus=retired shift=reverse lock=toggle");
                var joined = colours.GetProperty("party").Deserialize<uint[]>()!;
                var dismissed = colours.GetProperty("retiredParty").Deserialize<uint[]>()!;
                if (!joined.Contains(friend.Id) || dismissed.Contains(friend.Id) ||
                    _area.Objects[3].Attitude != 1 || _area.Objects[3].Colour.X >= 0)
                    throw new InvalidDataException("Recheck the installed Wizard's associate disclosure.");
                var stages = queue.GetProperty("samples");
                var withdrawn = queue.GetProperty("withdrawn");
                if (withdrawn.GetProperty("id").GetUInt32() != friend.Id ||
                    withdrawn.GetProperty("areaId").GetUInt32() != 0x7f000000 ||
                    withdrawn.GetProperty("playerAreaId").GetUInt32() == 0x7f000000 ||
                    withdrawn.GetProperty("clientKnownLifetime").ValueKind != JsonValueKind.Null)
                    throw new InvalidDataException("Missing same-area associate withdrawal.");
                int cancellations = RustHost.TabTargetStats().QueueCancels;
                _queueLabels = queue.GetProperty("labels");
                _queueRows = stages[0];
                _acceptCancel = reentry;
                int portraits = RustHost.TabTargetStats().PartyLocks;
                fixed (uint* party = joined, after = dismissed)
                {
                    try
                    {
                        _area.PartyIds = party;
                        _area.PartyCount = joined.Length;
                        if (Click(friend, 1, 1) || !TabTarget.PartyLock.Enforce("0") ||
                            Click(friend, 1) || TabTargetService.Lock != 0)
                            throw new InvalidDataException("CX consumed Ctrl or a disabled portrait.");
                        TabTarget.PartyLock.Release();
                        if (!Click(friend, 1) || TabTargetService.Lock != friend.Id || interact.Lock != friend.Id ||
                            RustHost.TabTargetStats().PartyLocks != portraits + 1 ||
                            RustHost.TabTargetStats().Clicks != clicks + 2)
                            throw new InvalidDataException("CX did not consume the live member portrait.");
                        LockedFrame(3, 1);
                        if (!Key(attack, true) || Key(attack, false) || _attackCalls != 2 ||
                            RustHost.TabTargetStats().AttackKeys != attacks + 1 || TabTargetService.Lock != friend.Id)
                            throw new InvalidDataException("CX attacked the friendly associate.");
                        offs = _offs;
                        releases = _releases;
                        _area.PartyIds = after;
                        _area.PartyCount = dismissed.Length;
                        _area.Objects[3].Attitude = retiredReaction;
                        _queueRows = stages[1];
                        present();
                        Released(friend, offs, releases);
                        if (_queueReads != 0 || _queueCalls != 0 || RustHost.TabTargetStats().QueueCancels != cancellations)
                            throw new InvalidDataException("CX cancelled a living, disclosed party target.");
                        _queueRows = stages[2];
                        _area.Count = 3;
                        present();
                        present();
                        var current = _queueRows[0];
                        if (_queueError != null || _queueReads != 1 || _queueCalls != 1 ||
                            _cancel.Action != current.GetProperty("action").GetUInt16() ||
                            _cancel.Group != current.GetProperty("group").GetUInt16() ||
                            _cancel.Target != friend.Id || _cancel.Serial != current.GetProperty("widgetSerial").GetInt64() ||
                            RustHost.TabTargetStats().QueueCancels != cancellations + (reentry ? 1 : 0))
                            throw new InvalidDataException($"Unexpected CX queue dispatch {_queueReads}/{_queueCalls} after withdrawal.", _queueError);
                        if (reentry)
                            File.WriteAllText(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".tab-cancel",
                                JsonSerializer.Serialize(new { action = _cancel.Action, group = _cancel.Group,
                                    targetId = _cancel.Target, widgetSerial = _cancel.Serial, player }));
                        Console.WriteLine("CX target queue dismissal=quiet withdrawal=once repeat=quiet " +
                            (reentry ? "accepted=1" : "refused=1"));
                    }
                    finally
                    {
                        _area.PartyIds = null;
                        _area.PartyCount = 0;
                        _area.Count = 2;
                    }
                }
                Console.WriteLine("CX target portrait self=pass ctrl=pass disabled=pass associate=locked removed=cleared");
                if (!Key(attack, true) || Key(attack, false) || _attackCalls != 2 ||
                    RustHost.TabTargetStats().AttackKeys != attacks + 1 || TabTargetService.Lock != 0)
                    throw new InvalidDataException("CX attacked without a hostile candidate.");
                Console.WriteLine("CX target attack key=consumed refused=uncounted current=once repeat=quiet friendly=quiet empty=quiet");
                // The withdrawn associate's CounterSpell remains on this panel. A
                // reputation change on a different actor must never cancel it.
                void Guard(string field) => _area.Objects[3] =
                    Creature(guard, guard.GetProperty(field), colours.GetProperty("guard"));
                Guard("prior");
                _area.Count = 4;
                LookAt(3);
                var guardId = Identity(3);
                if (!TabTarget.Range.Enforce("50") || !Key(attack, true) || Key(attack, false) ||
                    _attackCalls != 2 || TabTargetService.Lock != 0 || guardId.Id == friend.Id)
                    throw new InvalidDataException("CX attacked a neutral guard.");
                Guard("enemy");
                _accepted = guardId;
                if (!Key(attack, true) || Key(attack, true, repeat: true) || Key(attack, false) ||
                    _attackCalls != 3 || _attack is not { } hostile || hostile != guardId ||
                    RustHost.TabTargetStats().AttackKeys != attacks + 2 || TabTargetService.Lock != guardId.Id)
                    throw new InvalidDataException($"Wrong CX hostile attack {_attackCalls}, {_attack}, lock {TabTargetService.Lock}.");
                LockedFrame(3, 0);
                using (var frame = new TargetFrameCheck.LockFrame(log, area, _area.Objects[3], () => _highlight))
                {
                    frame.CheckPortrait(() => LockedFrame(3, 0));
                    offs = _offs;
                    releases = _releases;
                    Guard("cleared");
                    present();
                    Released(guardId, offs, releases);
                    present();
                    Released(guardId, offs, releases);
                    frame.CheckHidden();
                }
                if (!Key(attack, true) || Key(attack, false) || _attackCalls != 3 || TabTargetService.Lock != 0 ||
                    _queueReads != 2 || _queueCalls != 1 || _queueError != null ||
                    RustHost.TabTargetStats().QueueCancels != cancellations + (reentry ? 1 : 0))
                    throw new InvalidDataException($"CX retained the enemy or cancelled another target {_queueReads}/{_queueCalls}.", _queueError);
                TabTarget.Range.Release();
                File.WriteAllText(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")! + ".tab-attack",
                    JsonSerializer.Serialize(new[] { received, hostile }.Select(row =>
                        new { id = row.Id, native = row.Native, known = row.Known, player })));
                Console.WriteLine("CX target enemy neutral=quiet attack=acquired palette=enemy cleared=once unrelated=retained");
                TabTarget.AttackKey.Release();
                Key(cast, true);
                Open(13, true);
                FollowAttack();
                if (RustHost.TabTargetStats().Pending == 0)
                    throw new InvalidDataException("Missing Preview during lock retirement.");
            }
            finally
            {
                _expected = 0;
                _expectedTarget = 0;
                _attack = _accepted = null;
                _attackCalls = 0;
                _queueLabels = _queueRows = default;
                _queueReads = _queueCalls = 0;
                _acceptCancel = false;
                _cancel = default;
                _queueError = null;
                TabTargetService.StopStandalone(generation, view, player);
            }
        }
        finally
        {
            TabTargetService.ReleaseWindowKeys(keys);
            TabTarget.Range.Release();
            TabTarget.Objects.Release();
            TabTarget.Filter.Release();
            TabTarget.AllyKey.Release();
            TabTarget.AttackKey.Release();
            TabTarget.PartyLock.Release();
            TabTarget.Cast.Release();
            TabTarget.Enabled.Release();
        }
        var retired = RustHost.TabTargetStats();
        var stopped = new TargetMouseInput(_area.Objects[2].Id, _area.Objects[2].NativeLifetime, _area.Objects[2].KnownLifetime);
        if (_mouseError != null || _highlight != null || _mouse != null || _released != stopped || _off != stopped ||
            retired.Ready != 0 || retired.Pending != 0 || retired.Lock != 0 || _fires != 3 ||
            KnobFile.Writes != writes || MouseLookService.ActivateStandalone(generation, view, ref source))
            throw new InvalidDataException("CX retained a retired owner, action or key.");
        Console.WriteLine("CX target stop pending=retired lock=retired mouse=off highlight=released");
        _fires = 0;
        Console.WriteLine("CX target prompt spell=14 owner=exact tap=release repeat=held keyboard=blocked dialog=blocked inactive=retired stale=refused malformed=retired withdrawal=quiet focus=quiet cursor=once pending=retired");
    }

    internal static void Run(DbId camera, DbId scene, Action present, HookService hooks, KeyNames.WindowKeys keys, bool reentry, ExtenderLog log, SeamRegistry registry)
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
                // Keep this view for the PostPresent ownership check.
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
                        CheckArea(generation, view, keys, action, camera, scene, present, reentry, log, registry);
                    }
                }
                finally
                {
                    wizard.HasTargetOwner = null;
                    StandaloneSpellCatalog.Release(wizard);
                }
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