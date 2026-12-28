using System.Numerics;
using System.Text.Json;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Chat.Core;
using CX.Services.Interact;

namespace NWNAnalog.Upgrade;

internal sealed class InteractPressCheck : IInteractPress
{
    private QueuedAction[] _rows = [];
    public ReadOnlySpan<QueuedAction> Actions => _rows;
    public bool WindowAdmitted { get; set; }
    public uint Hovered => throw new InvalidDataException("Inactive action camera read hover.");
    private (Vector3 From, Vector3 To)? _ray;

    public bool ClearLineOfSight(Vector3 from, Vector3 to)
    {
        _ray = (from, to);
        return false;
    }

    internal void Run(string path, KeyNames.WindowKeys window)
    {
        using var document = JsonDocument.Parse(File.ReadAllBytes(path));
        var engine = new InteractEngineWorld(this);
        if (MouseLookService.ActionHeld || engine.Crosshair != TypingSignal.ObjectInvalid ||
            engine.Lock != TypingSignal.ObjectInvalid)
            throw new InvalidDataException("Unexpected inactive press target.");
        if (engine.Sees(new(1, 2, -3), new(-4, 5, 6)) || _ray != (new Vector3(1, 2, -2), new Vector3(-4, 5, 7)))
            throw new InvalidDataException("CX sight endpoints or rejection changed.");

        void Check(string stage, int received, int visible, int current, params ushort[] groups)
        {
            _rows = document.RootElement.GetProperty(stage).EnumerateArray().Select(row => new QueuedAction(
                row.GetProperty("type").GetUInt16(), row.GetProperty("group").GetUInt16(),
                row.GetProperty("target").GetUInt32())).ToArray();
            var admitted = engine.QueuedActions;
            if (_rows.Length != received || admitted.Count != visible || (visible > 0 && admitted[0].GroupId != current) ||
                !admitted.SequenceEqual(_rows.Take(visible)))
                throw new InvalidDataException($"CX queue read failed at {stage}.");
            var world = InteractWorldDouble.Install();
            try
            {
                InteractKnobs.DoorKey.Set("F9");
                InteractInput.Use(new InteractKeyCheck(world, window, queue: admitted));
                uint door = world.Door(3f, open: true, leadsAway: true);
                int f9 = window.Code("F9");
                if (!world.PressCode(f9) || !world.ToggledDoors.SequenceEqual([door]) ||
                    !world.Cancelled.SequenceEqual(groups.Select(group => (InteractCore.AqCloseDoor, group))))
                    throw new InvalidDataException($"CX cancellations at {stage} were {string.Join(",", world.Cancelled)}.");
                InteractInput.KeyUp(f9);
            }
            finally
            {
                engine.ReleasePress();
                InteractWorldDouble.Restore();
            }
            if (admitted.Count != 0 || _rows.Length != received) throw new InvalidDataException("Retained or mutated queue.");
        }

        Check("full", 66, 65, 65470, 65534);
        Check("promoted", 65, 65, 65471, 65535, 65534);
        Check("special", 66, 65, 200, 65534);
        Check("empty", 0, 0, 0);
        Console.WriteLine("CX Interact press queue=current+64 promoted=65535,65534 special=first empty=clean sight=raised rejected=true");
    }
}
