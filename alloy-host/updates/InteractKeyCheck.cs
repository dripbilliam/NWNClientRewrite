using System.Numerics;
using CX.Framework;
using CX.Services.Interact;
using CX.Services.Hotkeys;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Give CX's own test world the installed window key reader. Its existing
// queue, object facts and action observations stay with the upstream suite.
internal sealed class InteractKeyCheck(InteractWorldDouble world, KeyNames.WindowKeys keys,
    IWindowKeymap? game = null, IReadOnlyList<QueuedAction>? queue = null,
    InteractEngineWorld? engine = null) : IInteractWindow
{
    public KeyNames.WindowKeys WindowKeys => keys;
    public Vector3 Player => world.Player;
    public IReadOnlyList<Thing> Things => world.Things;
    public IReadOnlyList<QueuedAction> QueuedActions => queue ?? world.QueuedActions;
    public uint Crosshair => world.Crosshair;
    public uint Lock => world.Lock;
    public bool KeysFree => engine?.KeysFree ?? world.KeysFree;
    public bool Sees(Vector3 from, Vector3 to) => world.Sees(from, to);
    public bool SoundExists(string resref) => world.SoundExists(resref);
    public string? GameKeyAction(int code) => game == null ? world.GameKeyAction(code) : GameKeymap.Action(code, game);
    public void CancelAction(ushort type, ushort group) => world.CancelAction(type, group);
    public void DefaultAction(uint id) => world.DefaultAction(id);
    public void ToggleDoor(uint id) => world.ToggleDoor(id);
    public void WalkTo(uint id, Vector3 point) => world.WalkTo(id, point);
    public void ShowLine(string text) => world.ShowLine(text);
    public void PlaySound(string resref) => world.PlaySound(resref);

    internal static void CheckWindow(KeyNames.WindowKeys keys, bool photo)
    {
        int f9 = keys.Code("F9"), mouse = keys.Code("Mouse4");
        if (!GameGate.InWorld || !KnobFile.Holding || photo != CX.Services.Camera.PhotoModeService.Active)
            throw new InvalidDataException("Expected a live CX world with the specified photo state.");
        var w = InteractWorldDouble.Install();
        try
        {
            InteractKnobs.DoorKey.Set("F9");
            InteractKnobs.Key.Set("Mouse4");
            var press = new InteractPressCheck();
            var engine = new InteractEngineWorld(press);
            InteractInput.Use(new InteractKeyCheck(w, keys, engine: engine));
            if (f9 <= 0 || mouse != -4 || UiHost.ResolveChord(f9) != InteractInput.Chord ||
                UiHost.ResolveChord(mouse) != InteractInput.Chord)
                throw new InvalidDataException("Missing CX Interact shortcut owner.");
            void Expect(bool open, bool gameplay = true, bool focus = true, bool typing = false,
                bool modal = false, bool editing = false)
            {
                foreach (var code in new[] { f9, mouse })
                    if (WindowInputs.InteractChord(code, gameplay, focus, typing, modal, editing) !=
                        (open ? InteractInput.Chord : null))
                        throw new InvalidDataException($"Unexpected Interact gate for {code}, open={open} photo={photo}.");
            }
            Expect(true);
            uint door = w.Door(1.5f);
            void Refused()
            {
                if (engine.KeysFree || WindowInputs.FireInteract(f9, false) ||
                    WindowInputs.FireInteract(mouse, false) || w.Acts.Count != 0 || w.Lines.Count != 0)
                    throw new InvalidDataException("An ineligible Interact press fired.");
                InteractInput.KeyUp(f9);
                InteractInput.KeyUp(mouse);
            }
            Refused();
            press.WindowAdmitted = true;
            if (photo)
            {
                if (UiHost.AnyKeyboardOwner || UiHost.AnySuppressChords)
                    throw new InvalidDataException("A separate owner obscured the Photo Mode check.");
                Refused();
                Console.WriteLine("CX Interact photo active=refused keyboard=free chord=resolved owner=KeysFree");
                return;
            }

            if (!engine.KeysFree || new InteractEngineWorld().KeysFree)
                throw new InvalidDataException("Unexpected standalone or unbound Interact gate.");
            Expect(false, gameplay: false);
            Expect(false, focus: false);
            Expect(false, typing: true);
            Expect(false, editing: true);
            Expect(false, modal: true);
            var window = new Window(0, 0, 1, 1) { OnKey = (_, _) => true };
            try
            {
                UiHost.RequestKeyboard(window, true);
                Expect(false);
                UiHost.RequestKeyboard(window, false);
                window.SuppressChords = true;
                Expect(false);
            }
            finally
            {
                UiHost.RequestKeyboard(window, false);
                UiHost.Unregister(window);
            }
            try
            {
                WindowInputs.PublishSession(true, modal: true, optionsShown: true);
                Expect(false);
                WindowInputs.PublishSession(true, hudHidden: true);
                if (GameGate.InGame || !GameGate.InWorld) throw new InvalidDataException("Expected a hidden HUD.");
                Expect(true);
                if (!WindowInputs.FireInteract(f9, false) || !WindowInputs.FireInteract(f9, true) ||
                    !w.Acts.SequenceEqual([door])) throw new InvalidDataException("Hidden HUD key or repeat.");
                InteractInput.KeyUp(f9);
                if (WindowInputs.FireInteract(mouse, false) || !w.Acts.SequenceEqual([door, door]))
                    throw new InvalidDataException("Mouse4 did not fire once and pass through.");
            }
            finally { WindowInputs.PublishSession(true); }
            Expect(true);
            Console.WriteLine("CX Interact gate gameplay=required focus=required typing=blocked edit=blocked modal=blocked owner=blocked suppress=blocked options=blocked hidden=live F9=once Mouse4=passed resumed=live");
        }
        finally { InteractWorldDouble.Restore(); }
    }

    // At character acceptance the renderer is running but no area or Interact
    // world exists. Looking up by name first avoids initializing the group here.
    internal static void BeforeArea(ExtenderLog log)
    {
        const string key = "interact.doorkey";
        if (KnobGroup.Find(key) is not Knob<string> door || door.Enforced ||
            ServerPolicy.Count != 0 || ServerPolicy.Send != null || !KnobFile.Holding)
            throw new InvalidDataException("Interact not ready for pre-area policy.");
        int writes = KnobFile.Writes, session = ServerPolicy.Session;
        var knobs = InteractKnobs.G.Knobs.ToArray();
        var stored = knobs.Select(k => k.FormatStored()).ToArray();
        HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected UI event."));
        try
        {
            if (!HotkeyServerLinkService.ReceiveStandalone("""
                P6Ginteract.doorkey=F9
                interact.enabled=1
                interact.key=Mouse4
                interact.transitionkey=F7
                interact.lootkey=F6
                interact.pickupkey=F8
                interact.talkkey=F5
                interact.activatablekey=F4
                interact.transition=0
                interact.loot=0
                interact.pickup=0
                interact.door=0
                interact.talk=0
                interact.activatable=0
                interact.range=1.5
                interact.cycle=1
                interact.feedbacktext=0
                interact.feedbacksound=1
                interact.sound=gui_select
                """u8) || knobs.Length != 19 || ServerPolicy.Count != knobs.Length ||
                knobs.Any(k => !k.Enforced || ServerPolicy.TryGet(k.Key, out _)) ||
                !stored.SequenceEqual(knobs.Select(k => k.FormatStored())) || door.V != "F9" ||
                InteractKnobs.Range.V != 1.5f || !InteractKnobs.Cycle.V || InteractKnobs.FeedbackText.V ||
                InteractKnobs.Sound.V != "gui_select" || UiHost.ResolveChord(-4) == InteractInput.Chord)
                throw new InvalidDataException("Missing pre-area Interact policy or premature chord.");
            if (!HotkeyServerLinkService.ReceiveStandalone("P6Ginteract.doorkey=Escape\ninteract.range=999"u8) ||
                door.V != "F9" || InteractKnobs.Range.V != 1.5f || !PolicyRefusals.All().Any(r => r.Key == key))
                throw new InvalidDataException("A refused policy displaced an accepted Interact value.");
            if (!HotkeyServerLinkService.ReceiveStandalone("P6Ginteract.doorkey=Ctrl\ninteract.range=4"u8) ||
                door.V != "Ctrl" || InteractKnobs.Range.V != 4f || PolicyRefusals.All().Any(r => r.Key == key))
                throw new InvalidDataException("Interact did not accept a policy correction.");
        }
        finally { HotkeyServerLinkService.StopStandalone(); }
        if (knobs.Any(k => k.Enforced) || ServerPolicy.Count != 0 || ServerPolicy.Session != session + 1 ||
            ServerPolicy.Send != null || KnobFile.Writes != writes || !stored.SequenceEqual(knobs.Select(k => k.Format())))
            throw new InvalidDataException("Early Interact policy survived disconnect.");
        Console.WriteLine("CX Interact policy before-area=19 refused=escape,range corrected=true disconnect=restored writes=0");
    }

    internal static void Run(KeyNames.WindowKeys window, ExtenderLog log)
    {
        int writes = KnobFile.Writes;
        if (!KnobFile.Holding || InteractKnobs.G.Knobs.Any(k => k.Enforced))
            throw new InvalidDataException("Expected untouched Interact settings.");
        int f9 = window.Code("F9"), ctrl = window.Code("Ctrl");
        static void Receive(ReadOnlySpan<byte> bytes)
        {
            if (!HotkeyServerLinkService.ReceiveStandalone(bytes))
                throw new InvalidDataException("Missing interaction policy envelope.");
        }
        bool retired = false;
        var w = InteractWorldDouble.Install();
        try
        {
            HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected UI event."));
            var source = new InteractKeyCheck(w, window with { Key = name =>
                retired ? throw new InvalidDataException("Retired key reader.") : window.Key(name) });
            InteractKnobs.DoorKey.Set("F9");
            if (InteractInput.Use(source) != w || UiHost.ResolveChord(f9) != InteractInput.Chord)
                throw new InvalidDataException("Door key missed the active window.");
            uint door = w.Door(4f, open: true, leadsAway: true);
            w.TrackQueue = true;
            ushort a = w.Queue(InteractCore.AqCloseDoor, door);
            ushort move = w.Queue(InteractCore.AqMove, door);
            ushort b = w.Queue(InteractCore.AqCloseDoor, door);
            if (!w.PressCode(f9) || !w.PressCode(f9, repeat: true) ||
                !w.Cancelled.SequenceEqual([(InteractCore.AqCloseDoor, b), (InteractCore.AqCloseDoor, a)]) ||
                w.QueuedActions.Count != 2 || w.QueuedActions[0].GroupId != move ||
                w.QueuedActions[1].ActionType != InteractCore.AqCloseDoor ||
                !w.ToggledDoors.SequenceEqual([door]) || w.Walks.Count != 0)
                throw new InvalidDataException("Wrong close, queue order or key echo.");
            InteractInput.KeyUp(f9);

            Receive("P6Ginteract.doorkey=Ctrl"u8);
            Receive("P6Ginteract.doorkey=Mouse1"u8);
            if (ServerPolicy.Count != 1 || !InteractKnobs.DoorKey.Enforced || InteractKnobs.DoorKey.Own != "F9" ||
                InteractKnobs.DoorKey.V != "Ctrl" || !PolicyRefusals.All().Any(r => r.Key == "interact.doorkey") ||
                w.PressCode(f9) ||
                UiHost.ResolveChord(ctrl) != InteractInput.Chord || w.PressCode(ctrl) ||
                !w.ToggledDoors.SequenceEqual([door, door]) || w.Cancelled.Count != 3)
                throw new InvalidDataException("Server modifier did not act and pass through.");
            InteractInput.KeyUp(ctrl);
            Receive("P6Ginteract.doorkey="u8);
            if (ServerPolicy.Count != 0 || InteractKnobs.DoorKey.Enforced ||
                UiHost.ResolveChord(f9) != InteractInput.Chord || w.PressCode(ctrl))
                throw new InvalidDataException("Door binding did not return after release.");
            Receive("P6Ginteract.cycle=1"u8);
            if (!InteractKnobs.Cycle.Enforced || !InteractKnobs.Cycle.V || !w.PressCode(f9) ||
                w.ToggledDoors.Count != 2 || w.Cancelled.Count != 3 || w.Lines.Count != 0)
                throw new InvalidDataException("Cycle failed to suppress the sole queued target.");
            InteractInput.KeyUp(f9);
            Receive("P6Ginteract.*="u8);
            if (ServerPolicy.Count != 0 || InteractKnobs.Cycle.Enforced)
                throw new InvalidDataException("Missing wildcard release.");
            w.Change(door, t => { t.Open = false; return t; });
            if (!w.PressCode(f9) || w.ToggledDoors.Count != 2 || w.Acts.Count != 3 ||
                w.QueuedActions[^1].ActionType != InteractCore.AqOpenDoor || w.Walks.Count != 0)
                throw new InvalidDataException("Closed door did not receive the default action.");
            InteractInput.KeyUp(f9);
            Receive("P6Ginteract.doorkey=Ctrl"u8);
            if (UiHost.ResolveChord(ctrl) != InteractInput.Chord)
                throw new InvalidDataException("Missing held key before disconnect.");
            HotkeyServerLinkService.StopStandalone();
            if (ServerPolicy.Send != null || ServerPolicy.Count != 0 || InteractKnobs.DoorKey.Enforced ||
                UiHost.ResolveChord(f9) != InteractInput.Chord || UiHost.ResolveChord(ctrl) == InteractInput.Chord)
                throw new InvalidDataException("Disconnect did not restore the player's key.");
            if (InteractInput.Use(null) != source) throw new InvalidDataException("Lost Interact owner.");
            retired = true;
            InteractKnobs.DoorKey.Set("F7");
            if (UiHost.ResolveChord(f9) == InteractInput.Chord || w.PressCode(f9))
                throw new InvalidDataException("Retired Interact accepted a key.");
        }
        finally
        {
            try { HotkeyServerLinkService.StopStandalone(); }
            finally { InteractWorldDouble.Restore(); }
        }
        if (KnobFile.Writes != writes) throw new InvalidDataException("Interaction checks wrote preferences.");
        Console.WriteLine("CX Interact window F9=close,open order=reverse move=retained echo=quiet Ctrl=passed cycle=quiet retired=true receiver=held Mouse1=refused wildcard=released disconnect=F9");
    }
}
