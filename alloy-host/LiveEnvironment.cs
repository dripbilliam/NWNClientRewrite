using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

#if !NWNANALOG_STANDALONE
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
#endif

internal sealed partial class LiveArea
{
    private readonly AreaLightInputs _areaLights = new();
    private FrameHoist _lighting;
    private int _areaFlags;
    private Vector3 _attenuation;

    internal unsafe void SetLighting(int areaFlags, bool night, bool shadows, Vector3 ambient, Vector3 diffuse,
                              Vector3 direction, Vector3 curve, byte chanceLightning = 0)
    {
        if (!float.IsFinite(ambient.LengthSquared()) || !float.IsFinite(diffuse.LengthSquared()) ||
            !float.IsFinite(direction.LengthSquared()) || !float.IsFinite(curve.LengthSquared()) ||
            curve.X <= 0 || curve.Y <= 0 || curve.Z < curve.Y)
            throw new InvalidDataException("Invalid area palette, direction or enhanced lamp settings.");
        _lighting = _areaLights.Set(Scene, ambient, diffuse, direction,
            areaFlags, night, new(_width, _cells / _width), curve.X, chanceLightning, LiveClient.NewAurObject);
        SunShadows = shadows;
        _areaFlags = areaFlags;
        _attenuation = curve;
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
        AreaLightInputs.PublishFog(Scene, scene, ref _lighting, colour, amount, start, end);
        colour.CopyTo(ScreenOwner.ClearRgba);
        CameraPresented = false;
        DbCamera.SetClipDist(Camera, near, far);
    }

    // The final camera can be an orthographic HUD. Keep the world view's
    // folded fog for diagnostics, never feed that receipt back into CX.
    private FrameHoist.ViewFog _worldFog;

    private void PrepareAreaLighting()
    {
        if (!_lighting.HaveAreaScene) throw new InvalidOperationException("Missing area lighting or fog state.");
        _lighting.PlaceableLights = Lamps;
        AlloyLights.LatchAtten(_attenuation.Y, _attenuation.Z, _attenuation.X);
        if (!AlloyLights.AttenLatched) throw new InvalidOperationException("Alloy rejected lamp falloff.");
    }

#if NWNANALOG_STANDALONE
    internal StandaloneArea.Binding BindFrameLighting()
    {
        PrepareAreaLighting();
        return AreaLightInputs.BindWorld(Scene, in _lighting, _areaFlags, LightningModels, Thunder);
    }

    internal void ObserveWorldFog(FrameHoist.ViewFog fog) => _worldFog = fog;
#else
    // CX has already read each view's fog from the scene and extended
    // its projection. Only the standalone area facts are absent.
    internal void FoldLighting(RenderSnapshot.Frame frame)
    {
        ref FrameHoist h = ref frame.Hoist;
        if (h.HaveArea || h.Area != 0)
            throw new InvalidOperationException("Another area provider owns this snapshot.");
        PrepareAreaLighting();
        if (frame.ViewCount > 0 && frame.Views[0].World && frame.Views[0].Scene == Scene)
            _worldFog = frame.Views[0].Fog;
        h = _lighting;
    }
#endif

    // Authored area setting for diagnostics. CX decides whether to cast.
    private bool SunShadows { get; set; }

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
#if NWNANALOG_STANDALONE
        fogAmount = _worldFog.Amount, areaFogAmount = _lighting.FogAmount, fogPath = _worldFog.Path,
#else
        fogAmount = _lighting.FogAmount,
#endif
        near = AlloyCamera.WorldView.Near, far = AlloyCamera.WorldView.Far
    };

    private void ClearAreaLights()
    {
        FrameInputs.FogOn = false;
        Array.Clear(ScreenOwner.ClearRgba, 0, 3);
#if NWNANALOG_STANDALONE
        _dayNight?.Dispose();
        _dayNight = null;
#endif
        _areaLights.Dispose();
        SunShadows = false;
    }
}
