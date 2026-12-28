using System.Numerics;
using CX.Engine;
using CX.Services.Interact;

namespace NWNAnalog.AlloyHost;

// The two arrays and the native polygon belong to one synchronous interaction_area call.
// Keep the wire word's full bit pattern when reading CX's signed AI field.
internal static unsafe class InteractObjectInputs
{
    internal static Thing? Read(uint id, uint player, int type, float* point, float* vertices, int count,
        long* row, uint* roster, int players)
    {
        if (point == null || row == null || count < 0 || (count != 0 && vertices == null) ||
            players < 0 || (players != 0 && roster == null))
            throw new InvalidDataException($"Invalid CX Interact data for {id}.");
        var position = new Vector3(point[0], point[1], point[2]);
        if (!float.IsFinite(position.LengthSquared()))
            throw new InvalidDataException($"Invalid CX Interact position for {id}.");
        foreach (var vertex in new ReadOnlySpan<Vector3>(vertices, count))
            if (!float.IsFinite(vertex.LengthSquared()))
                throw new InvalidDataException($"Invalid CX Interact outline for {id}.");

        checked
        {
            ushort aiFlags = (ushort)row[5];
            return InteractEngineWorld.Read(id, player, new InteractFields
            {
                Type = (byte)type, Position = position, Vertices = (Vec3*)vertices, VertexCount = count,
                State = (byte)row[0], Attitude = (byte)row[1], BodyBag = (int)row[2],
                Locked = (int)row[3], TrapShown = (int)row[4], AiFlags = unchecked((short)aiFlags),
                Lootable = (int)row[6], Highlightable = (int)row[7], AreaTransition = (int)row[8],
                MasterId = (uint)row[9], EquippedBy = (uint)row[10], Ghost = (int)row[11],
                IsTrap = (int)row[12], Visible = (byte)row[13],
                Roster = new ReadOnlySpan<uint>(roster, players)
            });
        }
    }
}
