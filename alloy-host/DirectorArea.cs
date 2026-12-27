using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Keep the accepted SET inputs that cannot be recovered from the world
    // transform. A take may start long after the original placements.
    private readonly record struct DirectorTile(int Orientation, int Elevation, Vector3 First, Vector3 Second,
        string Replacement, int Loop1, int Loop2, int Loop3);
    private readonly DirectorTile[] _directorTiles;
    private readonly float _directorStep;

    internal void CaptureDirectorArea(DirectorFrame f)
    {
        var set = string.IsNullOrEmpty(f.Tileset) ? Weather.Tileset : f.Tileset;
        if (string.IsNullOrEmpty(set)) f.Missing("tileset");
        f.Put("area", f.Id("area", Scene), new {
            width = _width, height = _cells / _width, heightStep = _directorStep,
            tileSize = TileBuild.TileSize, tileset = f.Resource(set, 2013)
        });
        var lights = new HashSet<int>();
        for (int index = 0; index < _cells; ++index)
        {
            int x = index % _width, y = index / _width;
            int tile = TileBuild.At(Scene, x, y);
            if (tile < 0 || !SceneDb.Objects.Valid(SceneDb.TileObj[tile])) { f.Missing("unobserved_tiles"); continue; }
            var obj = SceneDb.TileObj[tile];
            var t = _directorTiles[index];
            string id = f.Id("tile", obj);
            f.Put("tile", id, new {
                index, x, y, t.Orientation, t.Elevation, blank = SceneDb.TileBlank[tile],
                resource = f.Model(obj), replacement = f.TileReplacement(obj, t.Replacement),
                palette = new[] { t.First, t.Second }, loops = new[] { t.Loop1, t.Loop2, t.Loop3 }
            }, f.Pose(SceneDb.TilePos[tile], SceneDb.ObjRot[obj.Index], SceneDb.ObjScale[obj.Index]));
            CaptureDirectorRuns(f, obj, id);
            for (int i = 0; i < SceneDb.TileLightStride; ++i)
            {
                int k = SceneDb.TileLightIds[tile * SceneDb.TileLightStride + i];
                if (k < 0 || !SceneDb.Lights.LiveAt(k) || !lights.Add(k)) continue;
                f.Put("light", f.Id("light", SceneDb.Lights.IdAt(k)), new {
                    owner = id, position = SceneDb.LitPos[k], colour = SceneDb.LitColour[k],
                    radius = SceneDb.LitRange[k], multiplier = SceneDb.LitMultiplier[k],
                    shadows = SceneDb.LitShadow[k], dynamic = SceneDb.LitDynamic[k]
                });
            }
        }
        foreach (DbId obj in _props.Values)
        {
            int o = obj.Index;
            if (!SceneDb.Objects.Valid(obj) || _unposed.Contains(obj) || !SceneDb.ObjVisible[o] ||
                SceneDb.ObjScene[o] != Scene || SceneDb.ObjTint[o].W <= 0) continue;
            bool door = !_placeables.Contains(obj);
            if (door) f.Missing("door_fraction");
            string id = f.Id("prop", obj);
            var m = SceneDb.ObjWorld[o];
            f.Put("prop", id, new { resource = f.Model(obj), door, tint = SceneDb.ObjTint[o],
                scenery = SceneDb.HitObjStatic[o] }, f.Pose(m.Translation, DbAnim.RotOf(m), DbAnim.ScaleOf(m)));
            CaptureDirectorRuns(f, obj, id);
        }
        for (int i = 0; i < DbInputs.LightCount; ++i)
        {
            // The area sun contributes both ambient and diffuse parts. Their
            // accepted values are already in the environment below.
            if (!DbInputs.Light(i, out var l) || !l.Enabled || l.Obj == _areaLights.Sun || lights.Contains(l.Lit) ||
                !SceneDb.Objects.Valid(l.Obj) || SceneDb.ObjScene[l.Obj.Index] != Scene ||
                !SceneDb.ObjVisible[l.Obj.Index] || SceneDb.ObjTint[l.Obj.Index].W <= 0) continue;
            f.Put("light", f.Id("light", $"object/{l.Obj.Value}/{l.Id}"), new {
                l.Position, l.Colour, l.Radius, l.Multiplier, dynamic = !l.Static
            });
        }
        var sky = new string?[SceneDb.SkyBoxSlots];
        for (int i = 0; i < sky.Length; ++i) sky[i] = f.Model(SceneDb.SceneSky(Scene, i));
        f.Put("environment", f.Id("environment", Scene), new {
            ambient = FrameInputs.AreaAmbient, diffuse = FrameInputs.AreaDiffuse, direction = FrameInputs.AreaDiffuseDir,
            sun = FrameInputs.HasSun, shadows = SunShadows, time = AlloyRenderer.TimeOfDay,
            fog = new { enabled = _worldFog.On, _worldFog.Start, _worldFog.End, colour = FrameInputs.FogColor, amount = _lighting.FogAmount },
            sky, skyMode = SceneDb.SceneSkyCur[Scene.Index], skyBlend = SceneDb.SceneSkyT[Scene.Index],
            wind = AlloyRenderer.HasRuntime ? AlloyRenderer.Rt.AreaWind : Vector3.Zero,
            weather = new { Weather.Type, kind = Weather.CurrentKind.ToString(), Weather.Density, enabled = Weather.Enabled.V }
        });
        f.Put("camera", f.Id("camera", Camera), new {
            lens = "perspective", vertical_fov_deg = DbCamera.ViewAngleOf(Camera), aspect = (float)f.Width / f.Height,
            near = AlloyCamera.WorldView.Near, far = AlloyCamera.WorldView.Far
        }, f.Pose(DbCamera.PosOf(Camera), DbCamera.RotOf(Camera)));
        f.Missing("trap_disclosure");
        f.Missing("water_parameters");
    }
}
