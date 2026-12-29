using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.Upgrade;

// Inputs from TransitionTargets, EntityRegistry and the pointer presenter.
// Observe SeamDraw's normal fold and Rust's recorded Vulkan passes only.
internal sealed class TriggerParamsCheck
{
    private readonly Vector4[] _inputs;
    private long _enrolled, _drawn;
    private int _presented;

    internal TriggerParamsCheck(JsonElement polygon, DbId scene, uint id)
    {
        _inputs = polygon.GetProperty("params").EnumerateArray()
            .Select(p => new Vector4(p[0].GetSingle(), p[1].GetSingle(), p[2].GetSingle(), p[3].GetSingle())).ToArray();
        Vector4 clear = new(0, 0, 1, 0), hovered = new(0, 0, 1, .25f);
        if (!_inputs.SequenceEqual([clear, hovered, hovered, new(.125f, .75f, .5f, .25f), hovered, clear, clear]) ||
            DbTriggers.SetStandaloneParams(scene, id, Vector3.UnitX, 1))
            throw new InvalidDataException("Unexpected transition preferences or accepted params before creation.");
    }

    internal void Initial(DbTriggers.Entry entry, DbId gui, uint foreign)
    {
        if (entry.Colour != default) throw new InvalidDataException("New trigger retained a color.");
        Set(entry, _inputs[0]);
        if (DbTriggers.SetStandaloneParams(gui, (uint)entry.Payload, Vector3.UnitY, 1) ||
            DbTriggers.SetStandaloneParams(entry.Scene, foreign, Vector3.UnitX, 1) ||
            DbTriggers.SetStandaloneParams(entry.Scene, 0, Vector3.UnitX, 1) || entry.Colour != _inputs[0])
            throw new InvalidDataException("Foreign trigger params reached the exit.");
        Set(entry, _inputs[1]);
    }

    internal static void Retired(DbTriggers.Entry entry)
    {
        Vector4 saved = entry.Colour;
        if (DbTriggers.SetStandaloneParams(entry.Scene, (uint)entry.Payload, Vector3.UnitX, 1) || entry.Colour != saved)
            throw new InvalidDataException("CX accepted params for a retired exit.");
    }

    internal void Restored(DbTriggers.Entry entry)
    {
        if (entry.Colour != default) throw new InvalidDataException("Restored exit inherited an old hover.");
        Set(entry, _inputs[6]);
    }

    private static void Set(DbTriggers.Entry entry, Vector4 rgba)
    {
        long before = DbTriggers.Version;
        if (!DbTriggers.SetStandaloneParams(entry.Scene, (uint)entry.Payload, new(rgba.X, rgba.Y, rgba.Z), rgba.W) ||
            entry.Colour != rgba || !entry.Highlighted || !entry.Half || entry.Height != 0 ||
            DbTriggers.Version != before || DbTriggers.At(0) != entry)
            throw new InvalidDataException("Trigger params or identity mismatch.");
    }

    internal void BeforeFrame(DbTriggers.Entry entry, int frame)
    {
        // Same pointer on frame 2. Its color must persist without a second setter.
        if (frame is 1 or 3 or 4 or 5) Set(entry, _inputs[frame]);
        if (entry.Colour != _inputs[Math.Min(frame, 5)])
            throw new InvalidDataException($"Unexpected trigger color on frame {frame}.");
        _enrolled = TriggerHighlight.Enrolled;
        _drawn = TriggerHighlight.Drawn;
    }

    internal void Presented(int frame)
    {
        long enrolled = TriggerHighlight.Enrolled - _enrolled;
        long drawn = TriggerHighlight.Drawn - _drawn;
        int expected = frame is >= 1 and <= 4 ? 1 : 0;
        if (enrolled != expected || drawn != expected || frame != _presented)
            throw new InvalidDataException($"Trigger frame {frame} enrolled={enrolled} drawn={drawn} expected={expected}.");
        ++_presented;
    }

    internal void Complete(uint id)
    {
        if (_presented < 6) throw new InvalidDataException("Missing trigger hover or clear frame.");
        Console.WriteLine($"CX trigger params id={id} default=blue hover=held preference=changed reset=blue blocked=clear " +
            $"enrolled=4 drawn=4 suppressed={_presented - 4} retired=quiet");
    }
}
