using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Chat.Core;
using CX.Services.Interact;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Use resets CX's held-through-load and conversation state. Keep one world for
    // the session, with no area, callbacks or pending snapshot between visits.
    private static InteractWorld? _interact;

    private static InteractWorld CurrentInteract(int generation, long view)
    {
        RequireOwner();
        if (_interact is not { Active: { } input } world || input.View != view || input.Generation != generation ||
            _area?.Generation != generation || !_area.InventoryOwner(input.Player))
            throw new InvalidOperationException("Stale CX Interact input.");
        return world;
    }

    [UnmanagedCallersOnly]
    public static int CxInteractBegin(int generation, long view, uint player, int* keys, int count,
        delegate* unmanaged<long, byte*, int> windowKey,
        delegate* unmanaged<long, int, byte*, int, int> windowName,
        delegate* unmanaged<long, int, byte*, int, int> gameAction,
        delegate* unmanaged<long, float*, uint*, nint, nint, nint, int> area,
        delegate* unmanaged<long, int, int, int> cancel,
        delegate* unmanaged<long, uint, int> act,
        delegate* unmanaged<long, uint, float*, int> walk,
        delegate* unmanaged<long, byte*, int> sound,
        delegate* unmanaged<long, nint, int> aimArea,
        delegate* unmanaged<long, byte*, uint*, int> mouseActor,
        delegate* unmanaged<long, uint, nint, float*, int> tabArea,
        delegate* unmanaged<long, uint, int> toggleDoor)
    {
        try
        {
            RequireOwner();
            if (_interact?.Active != null || _ui == 0 || _resources == null || _area?.Generation != generation ||
                !_area.InventoryOwner(player) || view == 0 || keys == null || count != 4 || windowKey == null ||
                windowName == null || gameAction == null || area == null || cancel == null || act == null ||
                walk == null || sound == null || aimArea == null || mouseActor == null || tabArea == null || toggleDoor == null)
                throw new InvalidOperationException("Invalid CX Interact admission.");
            var input = new InteractArea(generation, view, player)
            {
                WindowKey = windowKey, WindowName = windowName, GameAction = gameAction,
                Area = area, Cancel = cancel, Act = act, ToggleDoor = toggleDoor, Walk = walk, Sound = sound, AimArea = aimArea, MouseActor = mouseActor, TabArea = tabArea
            };
            var modifiers = new ReadOnlySpan<uint>(keys, count);
            input.Keys = new(modifiers[0], modifiers[1], modifiers[2], modifiers[3], input.Code, input.Name);

            bool first = _interact == null;
            var world = _interact ??= new InteractWorld();
            world.Active = input;
            try
            {
                StartMouseLook(input);
#if NWNANALOG_STANDALONE
                PhotoKeys.Bind(input.Keys);
                TabTargetService.BindWindowKeys(input.Keys);
                input.TargetKeysBound = true;
#endif
                TabTargetService.StartStandalone(_log!, input.Keys, &ReadTargetArea, &TargetHilite);
                input.TabStarted = true;
                TabTargetFrame.InstallStandalone(_log!, input.TargetFrameSource);
                FeedbackLine.RegisterStandalone();
                if (first) InteractInput.Use(world);
                else InteractInput.KeysChanged();
                InteractInput.SoundChanged();
                if (world.Generation != generation) InteractInput.AreaLoaded();
                world.Generation = generation;
                world.LastView = view;
            }
            catch
            {
                if (first) ReleaseInteract();
                else ReleaseInteractArea();
                throw;
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInteractKey(int generation, long view, int code, int down, int repeat,
        int gameplay, int focused, int typing, int modal, int* used)
    {
        try
        {
            var world = CurrentInteract(generation, view);
            if (used == null || code == 0 || (uint)down > 1 || (uint)repeat > 1 ||
                (uint)gameplay > 1 || (uint)focused > 1 || (uint)typing > 1 || (uint)modal > 1)
                throw new ArgumentException("Invalid CX Interact key.");
            bool consumed = false;
            if (down == 0) InteractInput.KeyUp(code);
            else if (WindowInputs.InteractChord(code, gameplay != 0, focused != 0, typing != 0,
                modal != 0, _nui?.Editing == true) is { } chord)
            {
                if (chord == InteractInput.Chord) consumed = world.Press(code, repeat != 0);
                else if (chord == MouseLookService.StandaloneToggle)
                {
                    if (repeat == 0)
                    {
                        if (code < 0) chord.FireMouse(-code, 0);
                        else chord.Fire((uint)code, 0);
                    }
                    consumed = true;
                }
            }
            *used = consumed ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    // Key releases continue while the old world is gone and the new area is loading.
    [UnmanagedCallersOnly]
    public static int CxInteractUp(int code)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || code == 0) throw new InvalidOperationException("Invalid CX Interact key release.");
            if (_interact != null) InteractInput.KeyUp(code);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInteractEnd(int generation, long view)
    {
        try
        {
            RequireOwner();
            if (_interact?.Active is not { } input) return 0;
            if (input.Generation != generation || input.View != view)
                throw new InvalidOperationException("Stale CX Interact owner.");
            ReleaseInteractArea();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CxInteractClose(long lastView)
    {
        try
        {
            RequireOwner();
            if (_interact == null) return 0;
            if (_interact.Active != null || _interact.LastView != lastView)
                throw new InvalidOperationException("Stale CX Interact session release.");
            ReleaseInteract();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static void ReleaseInteractArea()
    {
        if (_interact == null) return;
        var input = _interact.Active;
        try
        {
            if (input?.TabStarted == true)
            {
                // CX clears the highlighted disclosure through this window.
                var frame = TabTargetFrame.StandaloneWindow;
                try { TabTargetFrame.ReleaseStandalone(); }
                finally { TabTargetService.StopStandalone(); }
                input.TabStarted = false;
                var last = RustHost.TabTargetStats();
                if (frame != null && UiHost.Windows.Contains(frame) || TabTargetFrame.StandaloneWindow != null ||
                    TabTargetFrame.Dragging || last.Ready != 0 || last.Lock != 0 || last.Pending != 0 || input.Hilite != 0 || input.TabError != null)
                    throw new InvalidOperationException("CX retained a retired lock or activation.", input.TabError);
            }
        }
        finally
        {
            _interact.Active = null;
            try
            {
                if (input?.MouseActive == true)
                {
                    try
                    {
#if NWNANALOG_STANDALONE
                        try { ReleaseFlight(); }
                        finally
                        {
                            PhotoKeys.Release(input.Keys);
                            if (input.MouseTargetBound)
                                MouseLookService.ReleaseWindowTarget(input.Generation, input.View, input.Player);
                        }
#else
                        ReleaseFlight();
#endif
                    }
                    finally
                    {
#if NWNANALOG_STANDALONE
                        MouseLookService.StopStandalone(input.Keys);
#else
                        MouseLookService.StopStandalone();
#endif
                    }
                    if (RustHost.TargetFireReady || RustHost.AimAssistReady || RustHost.MouseLookReport().FeedbackReady != 0)
                        throw new InvalidOperationException("CX retained a retired mouse target owner.");
                }
            }
            finally
            {
#if NWNANALOG_STANDALONE
                try { if (input?.TargetKeysBound == true) TabTargetService.ReleaseWindowKeys(input.Keys); }
                finally { FeedbackLine.ReleaseStandalone(); }
#else
                FeedbackLine.ReleaseStandalone();
#endif
            }
        }
    }

    private static void ReleaseInteract()
    {
        if (_interact == null) return;
        try { ReleaseInteractArea(); }
        finally
        {
            _interact = null;
            InteractInput.Use(null);
        }
    }

    internal static object? InteractStats() => _interact?.Active?.Stats;

    private sealed partial class InteractArea(int generation, long view, uint player)
    {
        internal readonly int Generation = generation;
        internal readonly long View = view;
        internal readonly uint Player = player;
        internal KeyNames.WindowKeys Keys = null!;
#if NWNANALOG_STANDALONE
        internal bool TargetKeysBound, MouseTargetBound;
#endif
        internal delegate* unmanaged<long, byte*, int> WindowKey;
        internal delegate* unmanaged<long, int, byte*, int, int> WindowName, GameAction;
        internal delegate* unmanaged<long, float*, uint*, nint, nint, nint, int> Area;
        internal delegate* unmanaged<long, int, int, int> Cancel;
        internal delegate* unmanaged<long, uint, int> Act, ToggleDoor;
        internal delegate* unmanaged<long, uint, float*, int> Walk;
        internal delegate* unmanaged<long, byte*, int> Sound;

        internal int Code(string name)
        {
            fixed (byte* p = Encoding.UTF8.GetBytes(name + "\0"))
            {
                int code = WindowKey(View, p);
                return code >= 0 ? code : throw new InvalidOperationException("Stale Interact key lookup.");
            }
        }

        internal string Name(int code) => Label(WindowName, code);
        internal string Label(delegate* unmanaged<long, int, byte*, int, int> get, int code)
        {
            Span<byte> bytes = stackalloc byte[256];
            int size;
            fixed (byte* p = bytes) size = get(View, code, p, bytes.Length);
            if (size == 0) return "";
            if (size < 0) throw new InvalidOperationException("Lost CX Interact key binding.");
            if (size > bytes.Length)
            {
                bytes = new byte[size];
                fixed (byte* p = bytes)
                    if (get(View, code, p, size) != size)
                        throw new InvalidOperationException("Changed CX Interact key binding.");
            }
            if (bytes[size - 1] != 0) throw new InvalidDataException("Unterminated Interact key binding.");
            return Encoding.UTF8.GetString(bytes[..(size - 1)]);
        }

        internal int Presses, Picks, Things, Queued, Sees, Blocked, Cancellations, Actions, DoorToggles, Walks, Feedback, Sounds;
        internal int Rejected, Conversations, LastCode, LastAction = -1, LastGroup = -1;
        internal uint LastTarget = TypingSignal.ObjectInvalid, Crosshair = TypingSignal.ObjectInvalid, Lock = TypingSignal.ObjectInvalid;
        internal uint Hovered = TypingSignal.ObjectInvalid;
        internal bool ActionHeld, MouseActive;
        internal int MouseEvents, MouseFlags, AimReads, AimCount;
        internal int TargetSerial, TargetAdmissions, TargetKinds, TargetFires;
        internal uint TargetHover;
        internal long TargetFire = -1;
        internal bool ReadingAim, ActivatingTarget;
        internal Exception? AimError;
        internal MouseLookService.WindowObject[] AimObjects = [];
        internal delegate* unmanaged<long, nint, int> AimArea;
        internal delegate* unmanaged<long, byte*, uint*, int> MouseActor;
        internal int RequestCount, FeedbackReads;
        internal Exception? FeedbackError;
        internal object MouseStats
        {
            get
            {
                var r = RustHost.MouseLookReport();
                int toggle = MouseLookService.ToggleCodeIn(CameraService.Mode);
                return new {
                    toggle, toggleWins = toggle != 0 && UiHost.ResolveChord(toggle) == MouseLookService.StandaloneToggle,
                    inGame = GameGate.InGame, inWorld = GameGate.InWorld,
                    keyboard = UiHost.AnyKeyboardOwner, suppressed = UiHost.AnySuppressChords,
                    allowed = r.ActionAllowed != 0, crosshair = r.CrosshairVisible != 0,
                    autoTarget = r.AutoTarget != 0, assist = r.AssistOn != 0, radius = r.AssistPx,
                    scanned = r.Scanned, hits = r.Hits, fires = r.Fires,
                    drag = r.DragState, looks = r.Looks, clicks = r.Clicks, actions = r.Actions,
                    refused = r.WalksRefused, hidden = r.SelfHidden,
                    requests = RequestCount, samples = FeedbackReads,
                    feedbackReady = r.FeedbackReady != 0, feedbackOn = r.FeedbackOn != 0,
                    sent = r.FbSent, kind = r.FbKind, target = r.FbTarget, pending = r.FbQueued,
                    attacking = r.FbAttacking != 0, aiTarget = r.FbAiTarget
                };
            }
        }
        internal string LastFeedback = "";
        internal double[]? LastWalkPoint;
        internal object Stats => new
        {
            generation = Generation, view = View.ToString(System.Globalization.CultureInfo.InvariantCulture), player = Player,
            enabled = InteractKnobs.Enabled.V, cycle = InteractKnobs.Cycle.V, range = InteractKnobs.Range.V,
            keys = InteractKnobs.Keys.Select(k => k.V).ToArray(), presses = Presses, picks = Picks,
            things = Things, queued = Queued, sees = Sees, blocked = Blocked, cancellations = Cancellations,
            actions = Actions, doorToggles = DoorToggles, walks = Walks, feedback = Feedback, sounds = Sounds, rejected = Rejected,
            conversations = Conversations, lastCode = LastCode, bound = InteractInput.Chord.WantsKey(LastCode),
            lastTarget = LastTarget, lastAction = LastAction, lastGroup = LastGroup, lastFeedback = LastFeedback,
            lastWalkPoint = LastWalkPoint,
            hovered = Hovered, actionHeld = ActionHeld, crosshair = Crosshair, locked = Lock,
            mouseActive = MouseActive, mouseEvents = MouseEvents, mouseFlags = MouseFlags,
            cameraMode = CameraService.Mode, mouseHeld = MouseLookService.ActionHeld, cursor = AimAssist.CursorId(),
            aimReads = AimReads, aimCount = AimCount, aimTarget = AimAssist.AssistTarget,
            aimReady = RustHost.AimAssistReady, targetFireReady = RustHost.TargetFireReady,
            mouse = MouseStats, targetSerial = TargetSerial, targetAdmissions = TargetAdmissions, targetKinds = TargetKinds,
            targetHover = TargetHover, targetFires = TargetFires,
            tabReady = RustHost.TabTargetStats().Ready != 0, tabActive = TabTargetService.Active,
            tabLock = TabTargetService.Lock, tab = TargetStats()
        };

        internal bool Sent(int result)
        {
            if (result == 1) return true;
            if (result != 0) throw new InvalidOperationException("Lost CX Interact gameplay callback.");
            ++Rejected;
            return false;
        }
    }

    private sealed class InteractWorld : IInteractWindow
    {
        internal InteractArea? Active;
        internal int? Generation;
        internal long LastView;
        private readonly List<Thing> _things = new();
        private readonly List<QueuedAction> _queue = new();
        private InteractArea? _press;
        private nint _emitting;
        private Exception? _failure;

        public KeyNames.WindowKeys? WindowKeys => Active?.Keys;
        public bool KeysFree => _press != null && _press == Active;
        public Vector3 Player { get; private set; }
        public uint Crosshair => Input.Crosshair;
        public uint Lock => Input.Lock;
        public IReadOnlyList<QueuedAction> QueuedActions => _queue;
        private InteractArea Input
        {
            get
            {
                if (_failure != null) throw new InvalidOperationException("CX Interact world read failed.", _failure);
                return KeysFree ? _press! : throw new InvalidOperationException("Expired CX Interact press.");
            }
        }

        internal bool Press(int code, bool repeat)
        {
            if (_press != null) throw new InvalidOperationException("Nested CX Interact key.");
            _press = Active!;
            ++_press.Presses;
            _press.LastCode = code;
            try
            {
                bool result = WindowInputs.FireInteract(code, repeat);
                _ = Input;
                return result;
            }
            finally
            {
                _things.Clear();
                _queue.Clear();
                Player = default;
                _press = null;
                _failure = null;
            }
        }

        // CX asks for Things once, after its key/repeat gate. Keep current and
        // queued actions in that same snapshot through Pick and reverse cancellation.
        public IReadOnlyList<Thing> Things
        {
            get
            {
                var input = Input;
                Vector3 player = default;
                uint hovered = TypingSignal.ObjectInvalid;
                var handle = GCHandle.Alloc(this);
                try
                {
                    _emitting = GCHandle.ToIntPtr(handle);
                    int result = input.Area(input.View, &player.X, &hovered, _emitting,
                        (nint)(delegate* unmanaged<nint, uint, int, float*, float*, int, int*, int>)&EmitThing,
                        (nint)(delegate* unmanaged<nint, int, int, uint, int>)&EmitQueue);
                    _ = Input;
                    if (result != 0 || !float.IsFinite(player.LengthSquared()))
                        throw new InvalidDataException("Invalid CX Interact world snapshot.");
                }
                finally
                {
                    _emitting = 0;
                    handle.Free();
                }
                Player = player;
                input.Hovered = hovered;
                input.ActionHeld = MouseLookService.ActionHeld;
                input.Crosshair = input.ActionHeld ? hovered : TypingSignal.ObjectInvalid;
                input.Lock = TabTargetService.Lock is var id && id != 0 ? id : TypingSignal.ObjectInvalid;
                input.Things = _things.Count;
                input.Queued = _queue.Count;
                ++input.Picks;
                HitFeed.Sync();
                return _things;
            }
        }

        [UnmanagedCallersOnly]
        private static int EmitThing(nint context, uint id, int type, float* pos, float* outline, int count, int* facts)
        {
            var world = _interact;
            if (world == null || context == 0 || world._emitting != context) return -1;
            try
            {
                if (id == world.Input.Player || id == TypingSignal.ObjectInvalid || pos == null || facts == null ||
                    (type == TabTargetCore.TypeTrigger ? outline == null || count is < 3 or > 255 : count != 0))
                    throw new InvalidDataException($"Invalid CX Interact object {id}.");
                for (int i = 2; i < 12; i++)
                    if ((uint)facts[i] > 1) throw new InvalidDataException($"Invalid CX Interact flag {i} for {id}.");
                var t = new Thing { Id = id, Pos = Point(pos) };
                switch (type)
                {
                    case TabTargetCore.TypeCreature:
                        t.Kind = ThingKind.Creature;
                        t.Attitude = checked((byte)facts[1]) switch
                        {
                            TabTargetService.AttitudeFriend => Attitude.Friend,
                            TabTargetService.AttitudeNeutral => Attitude.Neutral,
                            _ => Attitude.Hostile
                        };
                        t.Dead = facts[5] != 0;
                        t.Lootable = facts[6] != 0;
                        t.Party = facts[9] != 0;
                        t.OtherPlayer = facts[10] != 0;
                        break;
                    case TabTargetCore.TypeItem:
                        t.Kind = ThingKind.Item;
                        t.Pending = facts[11] != 0;
                        break;
                    case TabTargetCore.TypePlaceable:
                        t.Kind = facts[2] != 0 ? ThingKind.BodyBag : ThingKind.Placeable;
                        t.Locked = facts[3] != 0;
                        t.TrapFound = facts[4] != 0;
                        t.Usable = facts[7] != 0;
                        t.Lootable = t.Kind == ThingKind.BodyBag && t.Usable;
                        break;
                    case TabTargetCore.TypeDoor:
                        t.Kind = ThingKind.Door;
                        t.Locked = facts[3] != 0;
                        t.TrapFound = facts[4] != 0;
                        InteractEngineWorld.ReadDoorState(ref t, checked((byte)facts[0]));
                        t.LeadsAway = facts[8] != 0;
                        break;
                    case TabTargetCore.TypeTrigger:
                        if (facts[8] == 0) throw new InvalidDataException("Expected an area transition.");
                        t.Kind = ThingKind.Transition;
                        t.LeadsAway = true;
                        t.Outline = new Vector3[count];
                        for (int i = 0; i < count; ++i) t.Outline[i] = Point(outline + i * 3);
                        break;
                    default: throw new InvalidDataException($"Unexpected CX Interact object class {type}.");
                }
                world._things.Add(t);
                return 0;
            }
            catch (Exception error) { world._failure ??= error; return -1; }

            static Vector3 Point(float* p)
            {
                var v = new Vector3(p[0], p[1], p[2]);
                return float.IsFinite(v.LengthSquared()) ? v : throw new InvalidDataException("Invalid Interact position.");
            }
        }

        [UnmanagedCallersOnly]
        private static int EmitQueue(nint context, int type, int group, uint target)
        {
            var world = _interact;
            if (world == null || context == 0 || world._emitting != context) return -1;
            try
            {
                world._queue.Add(new(checked((ushort)type), checked((ushort)group), target));
                return 0;
            }
            catch (Exception error) { world._failure ??= error; return -1; }
        }

        public bool Sees(Vector3 from, Vector3 to)
        {
            // Called by CX's unmanaged sight trampoline. Defer any exception
            // until Rust returns, before accepting an action or showing feedback.
            try
            {
                var input = Input;
                if (_area is not { } area || area.Generation != input.Generation || !SceneDb.Scenes.Valid(area.Scene))
                    throw new InvalidOperationException("Retired CX Interact scene.");
                var query = HitQuery.Ray(area.Scene, from + Vector3.UnitZ, to + Vector3.UnitZ, statics: false);
                query.Ground = false;
                query.Objects = false;
                query.WalkMesh = true;
                ++input.Sees;
                if (!HitTest.Cast(in query, out _)) return true;
                ++input.Blocked;
                return false;
            }
            catch (Exception error) { _failure ??= error; return false; }
        }

        public string? GameKeyAction(int code)
        {
            if (Active is not { } input) return null;
            string action = input.Label(input.GameAction, code);
            return action.Length == 0 ? null : action;
        }

        public bool SoundExists(string resref)
        {
            if (Active == null || string.IsNullOrWhiteSpace(resref)) return false;
            var catalog = _resources ?? throw new InvalidOperationException("Missing Interact catalog.");
            int kind = catalog.StorageKind(resref.ToLowerInvariant(), ResTypes.Wav);
            return kind >= 0 ? kind != 0 : throw new InvalidDataException("Invalid Interact sound catalog lookup.");
        }

        public void CancelAction(ushort actionType, ushort groupId)
        {
            var input = Input;
            input.LastAction = actionType;
            input.LastGroup = groupId;
            if (input.Sent(input.Cancel(input.View, actionType, groupId))) ++input.Cancellations;
        }

        public void DefaultAction(uint id)
        {
            var input = Input;
            input.LastTarget = id;
            if (input.Sent(input.Act(input.View, id))) ++input.Actions;
        }

        public void ToggleDoor(uint id)
        {
            var input = Input;
            input.LastTarget = id;
            if (input.Sent(input.ToggleDoor(input.View, id))) ++input.DoorToggles;
        }

        public void WalkTo(uint id, Vector3 point)
        {
            var input = Input;
            input.LastTarget = id;
            if (input.Sent(input.Walk(input.View, id, &point.X)))
            {
                input.LastWalkPoint = [point.X, point.Y, point.Z];
                ++input.Walks;
            }
        }

        public void ShowLine(string text)
        {
            var input = Input;
            FeedbackLine.Show(text);
            input.LastFeedback = text;
            ++input.Feedback;
        }

        public void PlaySound(string resref)
        {
            var input = Input;
            fixed (byte* p = Encoding.UTF8.GetBytes(resref + "\0"))
                if (input.Sent(input.Sound(input.View, p))) ++input.Sounds;
        }
    }
}
