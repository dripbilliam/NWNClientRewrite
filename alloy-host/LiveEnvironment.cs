using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int AreaFogInput(int generation, double red, double green, double blue,
                              double amount, double start, double end, double near, double far)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation)
                throw new InvalidOperationException("Invalid area fog state.");
            _area.SetFog(new((float)red, (float)green, (float)blue),
                         (float)amount, (float)start, (float)end, (float)near, (float)far);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int AreaLights(int generation, int areaFlags, int night, int shadows,
        double ar, double ag, double ab, double dr, double dg, double db,
        double x, double y, double z, double cutoff, double atRange, double maximum)
    {
        try
        {
            RequireOwner();
            if (_area == null || _area.Generation != generation)
                throw new InvalidOperationException("No current area for the directional lights.");
            _area.SetLighting(areaFlags, night != 0, shadows != 0,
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
    private int _areaFlags;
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

    internal void SetLighting(int areaFlags, bool night, bool shadows, Vector3 ambient, Vector3 diffuse,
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
        _areaFlags = areaFlags;
        _attenuation = curve;
        _lighting = new FrameHoist
        {
            // The snapshot uses the area identity only for cache invalidation.
            Area = (nint)Scene.Value, HaveArea = true, Night = night, Interior = (areaFlags & 1) != 0,
            Extent = new Vector2(_width, _cells / _width) * TileBuild.TileSize,
            Ambient = ambient, Diffuse = diffuse, RadiusMult = curve.X
        };
    }

    // RenderSnapshot.Publish reads the scene columns before the first view. A
    // zero amount still has a range. Negative starts are valid in dense fog.
    internal unsafe void SetFog(Vector3 colour, float amount, float start, float end, float near, float far)
    {
        if (!_lighting.HaveArea || !float.IsFinite(colour.LengthSquared()) || !float.IsFinite(amount) ||
            !float.IsFinite(start) || !float.IsFinite(end) || !float.IsFinite(near) || !float.IsFinite(far) ||
            near <= 0 || far <= near || end <= start || end <= near)
            throw new InvalidDataException("Invalid fog range, colour or camera planes.");
        nint scene = RequireSceneFacade();
        var rgb = new Vec3 { X = colour.X, Y = colour.Y, Z = colour.Z };
        ((delegate* unmanaged<nint, float, float, void>)SceneSlots.Table[18])(scene, start, end);
        ((delegate* unmanaged<nint, Vec3*, void>)SceneSlots.Table[21])(scene, &rgb);
        ((delegate* unmanaged<nint, void>)SceneSlots.Table[20])(scene);
        _lighting.HaveAreaScene = SceneDb.SceneFogOn[Scene.Index];
        _lighting.AreaFogStart = SceneDb.SceneFogNear[Scene.Index];
        _lighting.AreaFogEnd = SceneDb.SceneFogFar[Scene.Index];
        _lighting.FogColour = SceneDb.SceneFogColor[Scene.Index];
        _lighting.FogAmount = amount;
        colour.CopyTo(ScreenOwner.ClearRgba);
        CameraPresented = false;
        DbCamera.SetClipDist(Camera, near, far);
    }

    // The final camera can be an orthographic HUD. Keep the world view's
    // folded fog for diagnostics, never feed that receipt back into CX.
    private FrameHoist.ViewFog _worldFog;

    // CX has already read each view's fog from the scene and extended
    // its projection. Only the standalone area facts are absent.
    internal void FoldLighting(RenderSnapshot.Frame frame)
    {
        ref FrameHoist h = ref frame.Hoist;
        if (h.HaveArea || h.Area != 0)
            throw new InvalidOperationException("Another area provider owns this snapshot.");
        if (!_lighting.HaveAreaScene) throw new InvalidOperationException("Missing area lighting or fog state.");
        if (frame.ViewCount > 0 && frame.Views[0].World && frame.Views[0].Scene == Scene)
            _worldFog = frame.Views[0].Fog;
        h = _lighting;
        h.PlaceableLights = Lamps;
        AlloyLights.LatchAtten(_attenuation.Y, _attenuation.Z, _attenuation.X);
        if (!AlloyLights.AttenLatched) throw new InvalidOperationException("Alloy rejected lamp falloff.");
    }

    internal bool SunShadows => SceneDb.Lights.Valid(_diffuse) && SceneDb.LitShadow[_diffuse.Index];

    internal object LightStats() => new
    {
        eyeX = DbCamera.PosOf(Camera).X, eyeY = DbCamera.PosOf(Camera).Y, eyeZ = DbCamera.PosOf(Camera).Z,
        rotX = DbCamera.RotOf(Camera).X, rotY = DbCamera.RotOf(Camera).Y, rotZ = DbCamera.RotOf(Camera).Z,
        rotW = DbCamera.RotOf(Camera).W, verticalFov = DbCamera.ViewAngleOf(Camera),
        latched = AlloyLights.AttenLatched, radius = _lighting.RadiusMult,
        inverse = AlloyLights.Atten.X, factor = AlloyLights.Atten.Y, dayDim = AlloyLights.DayDim,
        ambient = FrameInputs.HasAreaAmbient, diffuse = FrameInputs.HasAreaDiffuse, sun = FrameInputs.HasSun,
        skyVisibility = new
        {
            area = FrameInputs.AreaPtr == (nint)Scene.Value, x = FrameInputs.AreaExtent.X, y = FrameInputs.AreaExtent.Y,
            wanted = SkyView.Wanted, fresh = CasterPass.SkyFresh, fit = !CasterPass.SkyMapFit.IsNone,
            map = !AlloyRenderer.VkSkyMap.IsNull, passes = CasterPass.SkyStats()
        },
        rainCover = new
        {
            wanted = Weather.CoverWanted, fresh = CasterPass.CoverFresh,
            layer = CasterPass.CoverLayer, bakes = CasterPass.CoverBakes, held = CasterPass.CoverHeld,
            focus = FrameInputs.HasFocus, interior = FrameInputs.Interior,
            centreX = CasterPass.CoverCentre.X, centreY = CasterPass.CoverCentre.Y,
            x = FrameInputs.Focus.X, y = FrameInputs.Focus.Y, cascades = CasterPass.CascadeCount
        },
        sunShadows = SunShadows, ambientR = FrameInputs.AreaAmbient.X, diffuseR = FrameInputs.AreaDiffuse.X,
        directionZ = FrameInputs.AreaDiffuseDir.Z,
        followsPlayer = SceneDb.Objects.Valid(SceneDb.CamFollow[Camera.Index]) &&
            AlloyRenderer.HasRuntime && AlloyRenderer.PlayerPos == SceneDb.ObjPos[SceneDb.CamFollow[Camera.Index].Index],
        timeOfDay = AlloyRenderer.TimeOfDay,
        areaFlags = AlloyRenderer.HasRuntime ? AlloyRenderer.Rt.AreaFlags : 0,
        windX = AlloyRenderer.HasRuntime ? AlloyRenderer.Rt.AreaWind.X : 0f,
        windY = AlloyRenderer.HasRuntime ? AlloyRenderer.Rt.AreaWind.Y : 0f,
        windZ = AlloyRenderer.HasRuntime ? AlloyRenderer.Rt.AreaWind.Z : 0f,
        blind = FrameInputs.Blind, fog = _worldFog.On, fogStart = _worldFog.Start, fogEnd = _worldFog.End,
        fogR = FrameInputs.FogColor.X, fogG = FrameInputs.FogColor.Y, fogB = FrameInputs.FogColor.Z,
        fogAmount = _lighting.FogAmount, near = AlloyCamera.WorldView.Near, far = AlloyCamera.WorldView.Far
    };

    private void ClearAreaLights()
    {
        FrameInputs.HasSun = false;
        FrameInputs.FogOn = false;
        Array.Clear(ScreenOwner.ClearRgba, 0, 3);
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
