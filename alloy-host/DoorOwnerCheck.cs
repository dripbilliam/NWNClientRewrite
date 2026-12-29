using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckDoorOwner(int generation, long id, byte* stage)
    {
        try
        {
            var area = CurrentArea(generation, id);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected an offscreen door check.");
            area.CheckDoorOwner(_log!, (uint)id, Text(stage));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Negative control immediately before withdrawal. Submit a raised prop
    // through the original Gob setter without a game-owned channel reader.
    private static unsafe void CheckUnboundPlacement(ExtenderLog log, DbId door, int kind)
    {
        nint shell = Facade.ObjectShell(door);
        if (shell == 0 || Facade.ObjectId(shell) != door || VisualXform.Size != 640 ||
            ((delegate* unmanaged<nint, int>)GobSlot(shell, 33))(shell) != kind || SceneDb.HitObjStatic[door.Index])
            throw new InvalidOperationException("Missing dynamic placement visual declaration.");
        var get = (delegate* unmanaged<nint, nint>)GobSlot(shell, 29);
        var set = (delegate* unmanaged<nint, nint, void>)GobSlot(shell, 28);
        byte* data = stackalloc byte[VisualXform.Size];
        new ReadOnlySpan<byte>((void*)get(shell), VisualXform.Size).CopyTo(new Span<byte>(data, VisualXform.Size));
        var pitch = new LerpFloat((nint)data + 4 * VisualXform.Stride);
        var lift = new LerpFloat((nint)data + 8 * VisualXform.Stride);
        pitch.Value = pitch.From = 90;
        lift.Value = lift.From = 3.5f;
        set(shell, (nint)data);
        var p = SceneDb.ObjPos[door.Index];
        var q = SceneDb.ObjRot[door.Index];
        float s = SceneDb.ObjScale[door.Index];
        VisualXform.Adjust(shell, ref p, ref q, ref s, out _);
        bool stored = new ReadOnlySpan<byte>((void*)get(shell), VisualXform.Size)
            .SequenceEqual(new ReadOnlySpan<byte>(data, VisualXform.Size));
        log.Info($"CX {(kind == 10 ? "door" : "placeable")} unbound setter stored={stored} raw={SceneDb.ObjPos[door.Index]} adjusted={p} " +
            $"refresh={EngineFn.LerpFloatRefresh != null} sample={EngineFn.LerpFloatLerped != null}");
        if (!stored || EngineFn.LerpFloatRefresh != null || EngineFn.LerpFloatLerped != null ||
            p != SceneDb.ObjPos[door.Index] || q != SceneDb.ObjRot[door.Index])
            throw new InvalidOperationException("Unexpected unbound placement input. Recheck native sampler availability.");
    }

    private DbId _checkedDoor;

    internal void CheckDoorOwner(ExtenderLog log, uint id, string stage)
    {
        DbAnim.Settle();
        DbFeed.FoldFrame();
        if (stage == "removed")
        {
            if (_checkedDoor.IsNull || SceneDb.Objects.Valid(_checkedDoor) || _props.ContainsKey(id) ||
                DbScene.Members(Scene).IndexOf(_checkedDoor) >= 0 || _placementVisuals.ContainsKey(_checkedDoor))
                throw new InvalidDataException("Retired door still in the scene.");
            log.Info($"CX door {_checkedDoor.Value} retired");
            _checkedDoor = default;
            return;
        }
        if (!_props.TryGetValue(id, out var door) || !SceneDb.Objects.Valid(door) ||
            DbScene.Members(Scene).IndexOf(door) < 0 || SceneDb.ObjScene[door.Index] != Scene ||
            !SceneDb.SceneIsWorld[Scene.Index] || !SceneDb.ObjVisible[door.Index])
            throw new InvalidDataException($"Missing visible door {id} on {stage}.");
        if (stage == "unbound chest")
        {
            CheckUnboundPlacement(log, door, 9);
            return;
        }
        if (_checkedDoor.IsNull) _checkedDoor = door;
        int o = door.Index, first = SceneDb.ObjPartFirst[o], count = SceneDb.ObjPartCount[o];
        var model = SceneDb.ObjModel[o] ?? throw new InvalidDataException("Door without model.");
        float alpha = SceneDb.HitObjFadeAlpha[o];
        log.Info($"CX door {door.Value} {stage} {model.Name} class={SceneDb.HitObjClass[o]} " +
                 $"static={SceneDb.HitObjStatic[o]} parts={count} alpha={alpha}");
        if (door != _checkedDoor || (SceneDb.HitObjClass[o] & HitTest.ClassDoor) == 0 ||
            SceneDb.HitObjClass[o] != model.Classification || SceneDb.HitObjStatic[o] ||
            (SceneDb.ObjFlags[o] & (ObjFlag.Tile | ObjFlag.Static)) != 0 || count <= 0 ||
            !CX.Alloy.DoorFade.LocalBounds(o, out var low, out var high, out var raw, out var rawRot) ||
            !float.IsFinite((high - low).LengthSquared()) || low == high)
            throw new InvalidDataException($"Invalid native door {id} at {stage}.");
        if (stage == "unbound") CheckUnboundPlacement(log, door, 10);
        if (stage is "ceiling" or "floor hatch" or "upright")
        {
            float lift = stage switch { "ceiling" => 3.5f, "floor hatch" => .1f, _ => 0f };
            var world = SceneDb.ObjWorld[o];
            if (!_placementVisuals.TryGetValue(door, out var owner) || _placementVisuals.Count != _props.Count ||
                raw != new System.Numerics.Vector3(4, 5, 0) || raw != SceneDb.ObjPos[o] ||
                MathF.Abs(rawRot.W) != 1 || MathF.Abs(world.Translation.Z - lift) > .0001f ||
                MathF.Abs(world.M33 - (lift == 0 ? 1 : 0)) > .0001f || alpha != 1)
                throw new InvalidDataException($"Unexpected {stage} fade input {raw}, {rawRot}, {world}, alpha={alpha}.");
            owner.RequireValid();
            log.Info($"CX door {door.Value} {stage} fade input={raw} world={world.Translation} alpha={alpha}");
        }
        float expected = stage switch
        {
            "closed" or "recovered" => 1f,
            "fading" => .5f,
            "floor" or "held" => HitTest.MinDoorAlpha,
            "recovering" => .75f,
            _ => alpha
        };
        if (!float.IsFinite(alpha) || alpha != expected)
            throw new InvalidDataException($"Unexpected door alpha on {stage}: {alpha}.");
        for (int p = first; p < first + count; ++p)
            if (SceneDb.PartFade[p] != alpha) throw new InvalidDataException($"Door part {p} diverges from pick alpha.");
    }
}
