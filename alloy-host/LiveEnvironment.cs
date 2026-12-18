using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int AreaLights(int generation, int interior, int night, int shadows,
        double ar, double ag, double ab, double dr, double dg, double db,
        double x, double y, double z, double cutoff, double atRange, double maximum)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation)
                throw new InvalidOperationException("No current area for the directional lights.");
            _area.SetLighting(interior != 0, night != 0, shadows != 0,
                new((float)ar, (float)ag, (float)ab), new((float)dr, (float)dg, (float)db),
                new((float)x, (float)y, (float)z), new((float)cutoff, (float)atRange, (float)maximum));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _sky, _ambient, _diffuse;
    private FrameHoist _lighting;
    private Vector3 _attenuation;

    // Alloy's own scene light records. Both belong to the area, independent
    // of the local lights carried by tiles and actors. A reach past the
    // directional threshold identifies the sun in DbLights.Walk.
    private DbId AreaLight(bool ambient)
    {
        const float reach = 10000f; // DbLights.SunReach
        var id = SceneDb.Lights.Alloc();
        if (id.IsNull) throw new InvalidOperationException("Alloy area light allocation failed.");
        int k = id.Index;
        SceneDb.LitObj[k] = _sky;
        SceneDb.LitTile[k] = default;
        SceneDb.LitPart[k] = SceneDb.LitMainSlot[k] = -1;
        SceneDb.LitDef[k] = null;
        SceneDb.LitPriority[k] = 0;
        SceneDb.LitRange[k] = SceneDb.LitRangeAlt[k] = reach;
        SceneDb.LitMultiplier[k] = 1f;
        SceneDb.LitAmbientOnly[k] = ambient;
        SceneDb.LitDynamic[k] = true;
        SceneDb.LitShadow[k] = false;
        SceneDb.LitPos[k] = Vector3.Zero;
        return id;
    }

    internal void SetLighting(bool interior, bool night, bool shadows, Vector3 ambient, Vector3 diffuse,
                              Vector3 direction, Vector3 curve)
    {
        if (!float.IsFinite(ambient.LengthSquared()) || !float.IsFinite(diffuse.LengthSquared()) ||
            !float.IsFinite(direction.LengthSquared()) || !float.IsFinite(curve.LengthSquared()) ||
            curve.X <= 0 || curve.Y <= 0 || curve.Z < curve.Y)
            throw new InvalidDataException("Invalid area palette, direction or enhanced lamp settings.");
        if (_sky.IsNull)
        {
            _sky = SceneDb.Objects.Alloc();
            if (_sky.IsNull) throw new InvalidOperationException("Alloy could not allocate the area light owner.");
            int o = _sky.Index;
            DbFeed.InitObject(o);
            SceneDb.ObjKindOf[o] = ObjKind.Empty;
            SceneDb.ObjModel[o] = null;
            SceneDb.ObjPos[o] = Vector3.Zero;
            SceneDb.ObjRot[o] = Quaternion.Identity;
            SceneDb.ObjScale[o] = 1f;
            DbScene.JoinNew(Scene, _sky);
            DbAnim.ObjectCreated(_sky);
            _ambient = AreaLight(true);
            _diffuse = AreaLight(false);
        }

        SceneDb.SceneAmbient[Scene.Index] = SceneDb.LitColour[_ambient.Index] = ambient;
        int d = _diffuse.Index;
        SceneDb.LitColour[d] = diffuse;
        SceneDb.LitShadow[d] = shadows;
        Vector3 position = direction.LengthSquared() > 1e-8f
            ? Vector3.Normalize(direction) * SceneDb.LitRange[d] : Vector3.Zero;
        // DbLights can reuse the entire rig across frames. Invalidate the sun
        // only when its source changes or the area retires.
        if (SceneDb.LitPos[d] != position) FrameInputs.HasSun = false;
        SceneDb.LitPos[d] = position;
        _attenuation = curve;
        _lighting = new FrameHoist
        {
            // The snapshot uses the area identity only for cache invalidation.
            Area = (nint)Scene.Value, HaveArea = true, Night = night, Interior = interior,
            Extent = new Vector2(_width, _cells / _width) * TileBuild.TileSize,
            Ambient = ambient, Diffuse = diffuse, RadiusMult = curve.X
        };
    }

    // Publish() folds stock game globals. This host owns the globals and
    // supplies their values before any consumer can see the published view.
    internal void FoldLighting(ref FrameHoist h)
    {
        if (!_lighting.HaveArea) throw new InvalidOperationException("Missing area light state.");
        h = _lighting;
        h.PlaceableLights = Lamps;
        AlloyLights.LatchAtten(_attenuation.Y, _attenuation.Z, _attenuation.X);
        if (!AlloyLights.AttenLatched) throw new InvalidOperationException("Alloy rejected lamp falloff.");
    }

    internal bool SunShadows => SceneDb.Lights.Valid(_diffuse) && SceneDb.LitShadow[_diffuse.Index];

    internal object LightStats() => new
    {
        latched = AlloyLights.AttenLatched, radius = _lighting.RadiusMult,
        inverse = AlloyLights.Atten.X, factor = AlloyLights.Atten.Y, dayDim = AlloyLights.DayDim,
        ambient = FrameInputs.HasAreaAmbient, diffuse = FrameInputs.HasAreaDiffuse, sun = FrameInputs.HasSun,
        sunShadows = SunShadows, ambientR = FrameInputs.AreaAmbient.X, diffuseR = FrameInputs.AreaDiffuse.X,
        directionZ = FrameInputs.AreaDiffuseDir.Z
    };

    private void ClearAreaLights()
    {
        FrameInputs.HasSun = false;
        if (SceneDb.Lights.Valid(_ambient)) SceneDb.Lights.Free(_ambient);
        if (SceneDb.Lights.Valid(_diffuse)) SceneDb.Lights.Free(_diffuse);
        if (SceneDb.Objects.Valid(_sky))
        {
            DbScene.ObjectDied(_sky);
            DbAnim.ObjectRetired(_sky);
            SceneDb.Objects.Free(_sky);
        }
    }
}
