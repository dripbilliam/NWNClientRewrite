using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

// One native pair per area. The client supplies scene records and CX's
// DbLights walk chooses and publishes the directional light.
internal sealed class AreaLightInputs : IDisposable
{
    private DbId _sky, _ambient, _diffuse;

#if NWNANALOG_STANDALONE
    // The original table is indexed by physical row. CX reads it only on a
    // weather or resource change. Keep empty entries and leave the row to CX.
    internal static unsafe string[] ReadWeatherModels(byte** cells, int count)
    {
        if (cells == null || count is < 1 or > 256)
            throw new InvalidDataException("Invalid weather model column.");
        var models = new string[count];
        for (int i = 0; i < count; i++)
            models[i] = System.Runtime.InteropServices.Marshal.PtrToStringUTF8((nint)cells[i]) ??
                throw new InvalidDataException("Missing weather model cell.");
        return models;
    }

    // Keep only the area's weak engine instance ID. Resolve the audio device
    // when CX actually calls it, on the owner thread of the current frame.
    internal static unsafe Action<int> BindThunder(int generation, ulong owner,
        delegate* unmanaged<ulong, int, int, int> play)
    {
        if (generation < 0 || owner == 0 || play == null)
            throw new InvalidDataException("Missing area thunder output.");
        return rolling =>
        {
            if (play(owner, generation, rolling) != 1)
                throw new InvalidOperationException("Area rejected CX thunder.");
        };
    }

    internal static StandaloneArea.Binding BindWorld(DbId scene, in FrameHoist lighting, int flags, string[]? models,
        Action<int>? thunder)
    {
        var binding = StandaloneArea.Bind(scene, in lighting);
        try
        {
            Weather.UpdateStandaloneStorm(scene, flags, in lighting, models, thunder);
            return binding;
        }
        catch
        {
            binding.Dispose();
            throw;
        }
    }

    internal static void ResetTexture(string name)
    {
        TexRegistry.QueueReset(name);
        Weather.NotifyStormTextureReset(name);
    }
#endif

    internal bool SunShadows => SceneDb.Lights.Valid(_diffuse) && SceneDb.LitShadow[_diffuse.Index];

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

    internal FrameHoist Set(DbId scene, bool shadows, Vector3 ambient, Vector3 diffuse, Vector3 direction,
        int areaFlags, bool night, Vector2 tiles, float radius, byte chanceLightning)
    {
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
            DbScene.JoinNew(scene, _sky);
            DbAnim.ObjectCreated(_sky);
            _ambient = AreaLight(true);
            _diffuse = AreaLight(false);
        }

        SceneDb.SceneAmbient[scene.Index] = SceneDb.LitColour[_ambient.Index] = ambient;
        int d = _diffuse.Index;
        SceneDb.LitColour[d] = diffuse;
        SceneDb.LitShadow[d] = shadows;
#if NWNANALOG_STANDALONE
        // DbLights.AreaTerm owns normalization, zero rejection and the direction
        // shared by the lighting and shadow passes.
        SceneDb.LitPos[d] = direction * SceneDb.LitRange[d];
#else
        Vector3 position = direction.LengthSquared() > 1e-8f
            ? Vector3.Normalize(direction) * SceneDb.LitRange[d] : Vector3.Zero;
        if (SceneDb.LitPos[d] != position) FrameInputs.HasSun = false;
        SceneDb.LitPos[d] = position;
#endif
        return new FrameHoist
        {
            // The snapshot uses the area identity only for cache invalidation.
            Area = (nint)scene.Value, HaveArea = true, Night = night, Interior = (areaFlags & 1) != 0,
            Extent = tiles * TileBuild.TileSize,
#if NWNANALOG_STANDALONE
            ChanceLightning = chanceLightning,
#endif
            Ambient = ambient, Diffuse = diffuse, RadiusMult = radius
        };
    }

    internal static unsafe void PublishFog(DbId id, nint scene, ref FrameHoist area,
        Vector3 colour, float amount, float start, float end)
    {
        var rgb = new Vec3 { X = colour.X, Y = colour.Y, Z = colour.Z };
        ((delegate* unmanaged<nint, float, float, void>)SceneSlots.Table[18])(scene, start, end);
        ((delegate* unmanaged<nint, Vec3*, void>)SceneSlots.Table[21])(scene, &rgb);
        ((delegate* unmanaged<nint, void>)SceneSlots.Table[20])(scene);
        area.HaveAreaScene = SceneDb.SceneFogOn[id.Index];
        area.AreaFogStart = SceneDb.SceneFogNear[id.Index];
        area.AreaFogEnd = SceneDb.SceneFogFar[id.Index];
        area.FogColour = SceneDb.SceneFogColor[id.Index];
        area.FogAmount = amount;
    }

    public void Dispose()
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
        _sky = _ambient = _diffuse = default;
    }
}
