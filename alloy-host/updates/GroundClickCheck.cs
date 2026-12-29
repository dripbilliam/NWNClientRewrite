using System.Numerics;
using CX.Alloy.Db;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal sealed class GroundClickCheck
{
    private readonly Vector3 _from = new(2, 2, 8), _to = new(2, 2, -8);
    private readonly long _walk;
    private readonly DbId _scene;
    private readonly HitResult _hit;

    internal GroundClickCheck(DbId scene)
    {
        _scene = scene;
        if (!long.TryParse(Environment.GetEnvironmentVariable("NWNANALOG_CHECK_WALK_MASK"), out _walk) || _walk == 0)
            throw new InvalidDataException("Missing surfacemat Walk input.");
        long plane = HitTest.GroundHits, casts = HitTest.Casts;
        if (!GroundClick.Cast(scene, _from, _to, _walk, out _hit) ||
            _hit.Point.Z is >= -.1f or < -1f || SceneDb.PartKindOf[_hit.Part] != PartKind.Aabb ||
            SceneDb.PartMeshDef[_hit.Part]!.Faces[_hit.Face].Surface != _hit.Surface ||
            (_walk & (1L << _hit.Surface)) == 0)
            throw new InvalidDataException($"Missing installed tile face for Walk {_walk:x}, surface={_hit.Surface} at {_hit.Point}.");

        long exclude = _walk & ~(1L << _hit.Surface);
        var outside = new Vector3(50, 50, 0);
        if (GroundClick.Cast(scene, _from, _to, exclude, out _) ||
            GroundClick.Cast(scene, _from, _to, 1L << HitQuery.TriggerSurface, out _) ||
            GroundClick.Cast(scene, _from, _to with { Z = 0 }, _walk, out _) ||
            GroundClick.Cast(scene, _from + outside, _to + outside, _walk, out _) ||
            HitTest.Casts != casts + 5 || HitTest.GroundHits != plane)
            throw new InvalidDataException("Unexpected floor outside the walk mask or segment.");
    }

    internal void Reloaded()
    {
        if (!GroundClick.Cast(_scene, _from, _to, _walk, out var hit) ||
            hit.Obj != _hit.Obj || hit.Surface != _hit.Surface || hit.Face != _hit.Face || hit.Point != _hit.Point)
            throw new InvalidDataException("The reloaded walkmesh lost the installed ground hit.");
    }

    internal void WithoutTile()
    {
        long plane = HitTest.GroundHits;
        if (!SceneDb.Scenes.Valid(_scene) || SceneDb.Objects.Valid(_hit.Obj) ||
            GroundClick.Cast(_scene, _from, _to, _walk, out _) || HitTest.GroundHits != plane)
            throw new InvalidDataException("Ground click retained a retired tile.");
    }

    internal void Released()
    {
        if (SceneDb.Scenes.Valid(_scene)) throw new InvalidDataException("Ground click owner still active.");
        Console.WriteLine($"CX ground click mask={_walk:x} surface={_hit.Surface} face={_hit.Face} below={_hit.Point.Z < 0} " +
            "excluded=miss short=miss outside=miss plane=0 tile=retired scene=retired");
    }
}
