using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Engine;

namespace NWNAnalog.AlloyHost;

// One installed Aurora sun per world. CX owns its part tree, light registry,
// directional classification, color correction and shadow direction.
internal sealed class AreaLightInputs : IDisposable
{
    private DbId _sun;
    internal DbId Sun => _sun;
    private bool _hasClearColour;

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

    private static unsafe DbId CreateSun(DbId scene, nint world, delegate* unmanaged<nint, nint, nint, nint> create)
    {
        if (create == null) throw new InvalidOperationException("Missing CX sun factory.");
        nint shell;
        fixed (byte* model = "gidy_sun\0"u8)
        fixed (byte* name = "sun\0"u8)
            shell = create((nint)model, (nint)name, 0);
        if (shell == 0) throw new InvalidDataException("Missing installed gidy_sun.");
        DbId sun = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(sun)) throw new InvalidDataException("Invalid CX sun object.");
        try
        {
            if (SceneDb.ObjModel[sun.Index] == null || ObjectSlots.PartByName(sun, "gidy_sun_amb") < 0 ||
                ObjectSlots.PartByName(sun, "gidy_sun_diff") < 0)
                throw new InvalidDataException("CX could not build the installed sun lights.");
            ObjectSlots.JoinScene(sun, shell, scene, world);
            if (SceneDb.ObjScene[sun.Index] != scene || Facade.SceneWord(shell) != world)
                throw new InvalidOperationException("CX refused the sun scene.");
            return sun;
        }
        catch
        {
            ObjectSlots.DestroyRecord(sun);
            throw;
        }
    }

    internal unsafe FrameHoist Set(DbId scene, Vector3 ambient, Vector3 diffuse, Vector3 direction,
        int areaFlags, bool night, Vector2 tiles, float radius, byte chanceLightning,
        delegate* unmanaged<nint, nint, nint, nint> create)
    {
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index])
            throw new InvalidOperationException("Invalid CX sun scene.");
        nint world = SceneDb.SceneFacade[scene.Index];
        if (world == 0 || Facade.SceneId(world) != scene)
            throw new InvalidOperationException("Missing CX world facade.");
        if (_sun.IsNull) _sun = CreateSun(scene, world, create);
        if (!SceneDb.Objects.Valid(_sun) || SceneDb.ObjScene[_sun.Index] != scene)
            throw new InvalidOperationException("Stale CX sun owner.");
        nint shell = Facade.ObjectShell(_sun);
        if (shell == 0 || Facade.ObjectId(shell) != _sun || Facade.SceneWord(shell) != world)
            throw new InvalidOperationException("Stale CX sun facade.");

        SceneAmbientInput.Set(world, ambient);
        DbLights.SunColour(true, ambient);
        DbLights.SunColour(false, diffuse);
        // The original area's SetGlobalLightDirection places gidy_sun at this
        // distance (CX Framework/SymbolMap.cs). CX reads radius from the model.
        Facade.SetXform(_sun, shell, direction * 9233.093f, Quaternion.Identity);
        DbAnim.ComposeFor(_sun);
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

    private static void SupplyClearColour(Vector3 colour)
    {
#if NWNANALOG_STANDALONE
        ScreenOwner.SupplyClearColor(colour);
#else
        // Retained v0.16.5 requires RGB input here. Its GL hook calls the
        // original game unconditionally and has no Rust screen state.
        colour.CopyTo(ScreenOwner.ClearRgba);
#endif
    }

    internal unsafe void PublishFog(DbId id, nint scene, ref FrameHoist area,
        Vector3 colour, float amount, float start, float end)
    {
        if (!SceneDb.Scenes.Valid(id) || !SceneDb.Objects.Valid(_sun) || SceneDb.ObjScene[_sun.Index] != id ||
            scene == 0 || SceneDb.SceneFacade[id.Index] != scene || area.Area != (nint)id.Value)
            throw new InvalidOperationException("Stale CX fog scene.");
        var rgb = new Vec3 { X = colour.X, Y = colour.Y, Z = colour.Z };
        ((delegate* unmanaged<nint, float, float, void>)SceneSlots.Table[18])(scene, start, end);
        ((delegate* unmanaged<nint, Vec3*, void>)SceneSlots.Table[21])(scene, &rgb);
        ((delegate* unmanaged<nint, void>)SceneSlots.Table[20])(scene);
        area.HaveAreaScene = SceneDb.SceneFogOn[id.Index];
        area.AreaFogStart = SceneDb.SceneFogNear[id.Index];
        area.AreaFogEnd = SceneDb.SceneFogFar[id.Index];
        area.FogColour = SceneDb.SceneFogColor[id.Index];
        area.FogAmount = amount;
        SupplyClearColour(colour);
        _hasClearColour = true;
    }

    public void Dispose()
    {
        if (_hasClearColour)
        {
            SupplyClearColour(Vector3.Zero);
            _hasClearColour = false;
        }
        if (SceneDb.Objects.Valid(_sun)) ObjectSlots.DestroyRecord(_sun);
        _sun = default;
    }
}
