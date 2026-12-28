using System.Numerics;
using CX.Framework;
using CX.Services.Interact;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Give CX's own test world the installed window key reader. Its existing
// queue, object facts and action observations stay with the upstream suite.
internal sealed class InteractKeyCheck(InteractWorldDouble world, KeyNames.WindowKeys keys) : IInteractWindow
{
    public KeyNames.WindowKeys WindowKeys => keys;
    public Vector3 Player => world.Player;
    public IReadOnlyList<Thing> Things => world.Things;
    public IReadOnlyList<QueuedAction> QueuedActions => world.QueuedActions;
    public uint Crosshair => world.Crosshair;
    public uint Lock => world.Lock;
    public bool KeysFree => world.KeysFree;
    public bool Sees(Vector3 from, Vector3 to) => world.Sees(from, to);
    public bool SoundExists(string resref) => world.SoundExists(resref);
    public string? GameKeyAction(int code) => world.GameKeyAction(code);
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
            InteractInput.Use(new InteractKeyCheck(w, keys));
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
            if (photo)
            {
                if (UiHost.AnyKeyboardOwner || UiHost.AnySuppressChords)
                    throw new InvalidDataException("A separate owner obscured the Photo Mode check.");
                Expect(false);
                Console.WriteLine("CX Interact photo active=refused keyboard=free");
                return;
            }

            Expect(true);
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
                uint door = w.Door(1.5f);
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

    internal static void Run(KeyNames.WindowKeys window)
    {
        int writes = KnobFile.Writes;
        if (!KnobFile.Holding || InteractKnobs.G.Knobs.Any(k => k.Enforced))
            throw new InvalidDataException("Expected untouched Interact settings.");
        int f9 = window.Code("F9"), ctrl = window.Code("Ctrl");
        bool retired = false;
        var w = InteractWorldDouble.Install();
        try
        {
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

            if (!InteractKnobs.DoorKey.Enforce("Ctrl") || w.PressCode(f9) ||
                UiHost.ResolveChord(ctrl) != InteractInput.Chord || w.PressCode(ctrl) ||
                !w.ToggledDoors.SequenceEqual([door, door]) || w.Cancelled.Count != 3)
                throw new InvalidDataException("Server modifier did not act and pass through.");
            InteractInput.KeyUp(ctrl);
            InteractKnobs.DoorKey.Release();
            if (UiHost.ResolveChord(f9) != InteractInput.Chord || w.PressCode(ctrl))
                throw new InvalidDataException("Door binding did not return after release.");
            if (!InteractKnobs.Cycle.Enforce("1") || !w.PressCode(f9) ||
                w.ToggledDoors.Count != 2 || w.Cancelled.Count != 3 || w.Lines.Count != 0)
                throw new InvalidDataException("Cycle failed to suppress the sole queued target.");
            InteractInput.KeyUp(f9);
            InteractKnobs.Cycle.Release();
            w.Change(door, t => { t.Open = false; return t; });
            if (!w.PressCode(f9) || w.ToggledDoors.Count != 2 || w.Acts.Count != 3 ||
                w.QueuedActions[^1].ActionType != InteractCore.AqOpenDoor || w.Walks.Count != 0)
                throw new InvalidDataException("Closed door did not receive the default action.");
            InteractInput.KeyUp(f9);
            if (InteractInput.Use(null) != source) throw new InvalidDataException("Lost Interact owner.");
            retired = true;
            InteractKnobs.DoorKey.Set("F7");
            if (UiHost.ResolveChord(f9) == InteractInput.Chord || w.PressCode(f9))
                throw new InvalidDataException("Retired Interact accepted a key.");
        }
        finally
        {
            InteractKnobs.DoorKey.Release();
            InteractKnobs.Cycle.Release();
            InteractWorldDouble.Restore();
        }
        if (KnobFile.Writes != writes) throw new InvalidDataException("Interaction checks wrote preferences.");
        Console.WriteLine("CX Interact window F9=close,open order=reverse move=retained echo=quiet Ctrl=passed cycle=quiet retired=true");
    }
}
