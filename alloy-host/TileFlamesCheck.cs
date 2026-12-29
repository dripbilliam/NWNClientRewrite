using System.Globalization;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckTileFlames(int generation, int index, int first, int second)
    {
        try
        {
            var area = CurrentArea(generation, 0);
            if (_ui != 0 || _window != null || _timing != null || _vk!.Presents != 0)
                throw new InvalidOperationException("Expected the offscreen flame check.");
            int tile = area.RequireActiveTile(index);
            DbAnim.Settle();
            DbFeed.FoldFrame();
            var a = SceneDb.TileFlame1[tile];
            var b = SceneDb.TileFlame2[tile];
            if ((!a.IsNull && a == b) || TileBuild.NumTileFlames(area.Scene, SceneDb.TilePos[tile]) !=
                (first != 0 ? 1 : 0) + (second != 0 ? 1 : 0))
                throw new InvalidDataException($"Unexpected flame slots {generation}/{index}: {a.Value}, {b.Value}.");
            Inspect(a, first);
            Inspect(b, second);
            if (SceneDb.TileFogged[tile] && !a.IsNull && !b.IsNull)
            {
                // A hidden tile distinguishes the native release value from
                // the value published on the newly attached flame parts.
                var point = SceneDb.TilePos[tile];
                CheckParts(a, 0f);
                CheckParts(b, 0f);
                try
                {
                    TileBuild.SetTileFlames(area.Scene, point, default, default);
                    CheckParts(a, 1f);
                    CheckParts(b, 1f);
                }
                finally { TileBuild.SetTileFlames(area.Scene, point, a, b); }
                CheckParts(a, 0f);
                CheckParts(b, 0f);
                _log!.Info($"CX flame parts {generation}/{index} hidden=0 detached=1 restored=0.");
            }

            static void CheckParts(DbId flame, float reveal)
            {
                int firstPart = SceneDb.ObjPartFirst[flame.Index], count = SceneDb.ObjPartCount[flame.Index];
                if (count <= 0) throw new InvalidDataException("Empty flame tree.");
                for (int p = firstPart; p < firstPart + count; p++)
                    if (SceneDb.PartReveal[p] != reveal || SceneDb.PartFade[p] != 1f)
                        throw new InvalidDataException($"Unexpected CX flame part {p} reveal={SceneDb.PartReveal[p]} fade={SceneDb.PartFade[p]}.");
            }

            void Inspect(DbId id, int clip)
            {
                if (clip == 0 && id.IsNull) return;
                if (clip == 0 || !SceneDb.Objects.Valid(id) || SceneDb.ObjScene[id.Index] != area.Scene ||
                    DbScene.Members(area.Scene).IndexOf(id) < 0 || !SceneDb.ObjVisible[id.Index] ||
                    !string.Equals(SceneDb.ObjModel[id.Index]?.Name, "fx_flame01", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid tile flame {generation}/{index} clip {clip}.");
                nint shell = Facade.ObjectShell(id);
                if (shell == 0 || Facade.ObjectId(shell) != id || new CX.Engine.Gob(shell).PartTree.Ptr == 0)
                    throw new InvalidDataException($"Missing CX flame factory tree for {id.Value}.");
                var pose = SceneDb.ObjPos[id.Index];
                if (SceneDb.ObjWorld[id.Index].Translation != pose || !float.IsFinite(pose.LengthSquared()) ||
                    pose == SceneDb.TilePos[tile] || !float.IsFinite(SceneDb.ObjRot[id.Index].LengthSquared()))
                    throw new InvalidDataException($"Invalid CX flame transform {id.Value}: {pose}.");
                var run = DbAnim.GetAnimation(id, clip.ToString(CultureInfo.InvariantCulture), out float time, out float length);
                if (clip == 255 ? run != 0 || length >= 0 || DbAnim.RunCount(id) != 0 :
                    run == 0 || length <= 0 || time < 0 || !float.IsFinite(time))
                    throw new InvalidDataException($"Unexpected source clip {clip}: time={time}, length={length}.");
                int lights = 0, emitters = 0;
                for (int l = 0; l < DbInputs.LightCount; ++l)
                    if (DbInputs.Light(l, out var light) && light.Obj == id) ++lights;
                for (int e = 0; e < DbInputs.EmitterCount; ++e)
                    if (DbInputs.Emitter(e, out var emitter) && emitter.Obj == id) ++emitters;
                _log!.Info($"CX flame {generation}/{index} id={id.Value} clip={clip} time={time} pose={pose} lights={lights} emitters={emitters}");
                if (lights != 1 || emitters != 2)
                    throw new InvalidDataException($"CX flame {id.Value} has {lights} lights, {emitters} emitters.");
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
