using System.Runtime.InteropServices;
using CX.Alloy.Db;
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
    private DbId _checkedDoor;

    internal void CheckDoorOwner(ExtenderLog log, uint id, string stage)
    {
        DbAnim.Settle();
        DbFeed.FoldFrame();
        if (stage == "removed")
        {
            if (_checkedDoor.IsNull || SceneDb.Objects.Valid(_checkedDoor) || _props.ContainsKey(id) ||
                DbScene.Members(Scene).IndexOf(_checkedDoor) >= 0)
                throw new InvalidDataException("Retired door still in the scene.");
            log.Info($"CX door {_checkedDoor.Value} retired");
            return;
        }
        if (!_props.TryGetValue(id, out var door) || !SceneDb.Objects.Valid(door) ||
            DbScene.Members(Scene).IndexOf(door) < 0 || SceneDb.ObjScene[door.Index] != Scene ||
            !SceneDb.SceneIsWorld[Scene.Index] || !SceneDb.ObjVisible[door.Index])
            throw new InvalidDataException($"Missing visible door {id} on {stage}.");
        if (_checkedDoor.IsNull) _checkedDoor = door;
        int o = door.Index, first = SceneDb.ObjPartFirst[o], count = SceneDb.ObjPartCount[o];
        var model = SceneDb.ObjModel[o] ?? throw new InvalidDataException("Door without model.");
        float alpha = SceneDb.HitObjFadeAlpha[o];
        log.Info($"CX door {door.Value} {stage} {model.Name} class={SceneDb.HitObjClass[o]} " +
                 $"static={SceneDb.HitObjStatic[o]} parts={count} alpha={alpha}");
        if (door != _checkedDoor || (SceneDb.HitObjClass[o] & HitTest.ClassDoor) == 0 ||
            SceneDb.HitObjClass[o] != model.Classification || SceneDb.HitObjStatic[o] ||
            (SceneDb.ObjFlags[o] & (ObjFlag.Tile | ObjFlag.Static)) != 0 || count <= 0 ||
            !CX.Alloy.DoorFade.LocalBounds(o, out var low, out var high, out _, out _) ||
            !float.IsFinite((high - low).LengthSquared()) || low == high)
            throw new InvalidDataException($"Invalid native door {id} at {stage}.");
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
