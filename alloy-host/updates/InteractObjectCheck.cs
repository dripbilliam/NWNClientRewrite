using System.Numerics;
using System.Text.Json;
using CX.Framework;
using CX.Services.Camera;
using CX.Services.Chat.Core;
using CX.Services.Interact;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static unsafe class InteractObjectCheck
{
    private const uint Actor = 0x80000003, Peer = 0x80000014;

    private static Thing? Read(int type, long[] fields, uint[] roster, Vector3[] vertices,
        uint id = Peer, Vector3 position = default)
    {
        fixed (long* row = fields)
        fixed (uint* players = roster)
        fixed (Vector3* polygon = vertices)
            return InteractObjectInputs.Read(id, Actor, type, &position.X, (float*)polygon, vertices.Length,
                row, players, roster.Length);
    }

    internal static void Run()
    {
        const uint none = TypingSignal.ObjectInvalid;
        long[] fields = [0, 1, 0, 0, 0, 0x8000, 1, 0, 0, Actor, none, 0, 0, 1];
        uint[] roster = [Actor, Peer];
        Thing? Creature() => Read(TabTargetCore.TypeCreature, fields, roster, []);
        if (Creature() is not { Kind: ThingKind.Creature, Dead: false, Attitude: Attitude.Friend,
                Party: true, OtherPlayer: true, Lootable: true }) throw new InvalidDataException("Interact associate.");
        fields[1] = fields[5] = 0;
        fields[6] = 2;
        fields[9] = none;
        roster[1] = 0x80000013;
        if (Creature() is not { Dead: true, Attitude: Attitude.Neutral, Party: false, OtherPlayer: false, Lootable: false })
            throw new InvalidDataException("Interact unclaimed creature.");
        fields[1] = 255;
        fields[5] = 65535;
        roster = new uint[PlayerIdentity.MaxPlayers];
        roster[^1] = Peer;
        if (Creature() is not { Dead: false, Attitude: Attitude.Hostile, OtherPlayer: true })
            throw new InvalidDataException("Interact last player.");
        Array.Resize(ref roster, roster.Length + 1);
        if (Creature() is not { OtherPlayer: false }) throw new InvalidDataException("Interact overlong roster.");
        fields[5] = 65536;
        try { Creature(); throw new InvalidDataException("Interact truncated AI word."); }
        catch (OverflowException) { }
        fields[5] = 1;
        fields[13] = 0;
        if (Creature() != null) throw new InvalidDataException("Interact hidden creature.");
        fields[13] = 1;
        fields[10] = Actor;
        if (Read(TabTargetCore.TypeItem, fields, [], []) != null) throw new InvalidDataException("Interact equipped item.");
        fields[10] = none;
        fields[11] = 1;
        if (Read(TabTargetCore.TypeItem, fields, [], []) is not { Kind: ThingKind.Item, Pending: true })
            throw new InvalidDataException("Interact pending pickup.");
        fields[2] = fields[3] = fields[4] = 1;
        Thing? Placeable() => Read(TabTargetCore.TypePlaceable, fields, [], []);
        if (Placeable() is not { Kind: ThingKind.BodyBag, Locked: true, TrapFound: true, Lootable: false })
            throw new InvalidDataException("Interact unusable bag.");
        fields[7] = 1;
        if (Placeable() is not { Lootable: true }) throw new InvalidDataException("Interact usable bag.");
        fields[2] = 0;
        if (Placeable() is not { Kind: ThingKind.Placeable, Usable: true, Lootable: false })
            throw new InvalidDataException("Interact ordinary placeable.");
        fields[0] = 2;
        fields[8] = 1;
        if (Read(TabTargetCore.TypeDoor, fields, [], []) is not { Kind: ThingKind.Door, Open: true, LeadsAway: true } door ||
            InteractCore.ActionType(door, true) != InteractCore.AqCloseDoor)
            throw new InvalidDataException("Interact linked door.");
        fields[13] = 0;
        Vector3[] triangle = [Vector3.Zero, Vector3.UnitX, Vector3.UnitY];
        Thing? Trigger(Vector3[] polygon) => Read(TabTargetCore.TypeTrigger, fields, [], polygon);
        if (Trigger([]) != null || Trigger(triangle[..2]) != null || Trigger(new Vector3[256]) != null ||
            Trigger(new Vector3[255]) is not { Outline.Length: 255 } ||
            Trigger(triangle) is not { Kind: ThingKind.Transition, Outline: { } copy })
            throw new InvalidDataException("Interact trigger bounds.");
        triangle[0] = Vector3.One;
        fields[12] = 1;
        if (copy[0] != Vector3.Zero || Trigger(triangle) != null) throw new InvalidDataException("Interact trap or stale vertices.");
        Console.WriteLine("CX Interact raw AI=16 roster=256 possession=changed visibility=honored items=checked bags=checked door=close polygon=3..255 trap=refused");
    }

    internal static void Exits(string path)
    {
        using var data = JsonDocument.Parse(File.ReadAllBytes(path));
        static Vector3 Point(JsonElement v) => new(v[0].GetSingle(), v[1].GetSingle(), v[2].GetSingle());
        foreach (string area in new[] { "dense_a", "dense_b" })
        {
            uint? owner = null;
            foreach (string state in new[] { "initial", "withdrawn", "restored", "hostile", "friendly" })
            {
                var input = data.RootElement.GetProperty(area).GetProperty(state);
                uint id = input[0].GetUInt32();
                owner ??= id;
                if (id != owner || input.GetArrayLength() != 18) throw new InvalidDataException("Changed trigger identity.");
                var vertices = input[3].EnumerateArray().Select(Point).ToArray();
                var fields = input.EnumerateArray().Skip(4).Select(value => value.GetInt64()).ToArray();
                var read = Read(input[1].GetInt32(), fields, [], vertices, id, Point(input[2]));
                if (state is "initial" or "restored")
                {
                    if (read is not { Kind: ThingKind.Transition, LeadsAway: true, Outline: { } outline } exit ||
                        !outline.SequenceEqual(vertices) || !InteractCore.Encloses(outline, InteractCore.WalkPoint(exit, Vector3.Zero)))
                        throw new InvalidDataException($"Interact {area} {state} walk.");
                }
                else if (read != null) throw new InvalidDataException($"Interact {area} accepted {state}.");
            }
            Console.WriteLine($"CX Interact {area} id={owner} exit=walk,withdrawn,walk traps=refused");
        }
    }
}
