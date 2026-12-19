using System;
using System.Collections.Generic;
using System.IO;
using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

/// <summary>One server area generation on Alloy's world thread. The session owns the catalog
/// and texture preload references. Dispose the old area before starting the next grid.</summary>
internal sealed partial class LiveArea : IDisposable
{
    internal DbId Scene { get; }
    internal DbId Camera { get; }
    internal int Generation { get; }
    internal int Count { get; private set; }
    internal bool Ready { get; private set; }

    private readonly SessionCatalog _resources;
    private readonly int _width, _cells;
    private readonly DbId _cameraObject;
    private readonly Dictionary<string, ModelDef> _models = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<ModelDef> _walkmeshes = new();
    private bool _disposed;

    internal LiveArea(SessionCatalog resources, int generation, int width, int height, double transition)
    {
        ArgumentNullException.ThrowIfNull(resources);
        if (width <= 0 || height <= 0 || (long)width * height >= SceneDb.MaxTiles)
            throw new InvalidDataException($"Invalid Alloy tile grid {width}x{height}.");
        float step = (float)transition;
        if (!(step > 0) || !float.IsFinite(step))
            throw new InvalidDataException($"Invalid SET height transition {transition}.");

        Generation = generation;
        _resources = resources;
        _width = width;
        _cells = width * height;
        Scene = DbScene.Create($"sceneWorldNWNAnalog{generation}");
        if (Scene.IsNull) throw new InvalidOperationException("Alloy scene allocation failed.");
        try
        {
            SceneDb.SceneIsWorld[Scene.Index] = true;
            TileBuild.InitGrid(Scene, width, height, 0, TileBuild.TileSize);
            TileBuild.SetTileset(step);

            _cameraObject = SceneDb.Objects.Alloc();
            if (_cameraObject.IsNull) throw new InvalidOperationException("Alloy camera object allocation failed.");
            int c = _cameraObject.Index;
            DbFeed.InitObject(c);
            SceneDb.ObjKindOf[c] = ObjKind.Empty;
            SceneDb.ObjModel[c] = null;
            SceneDb.ObjPos[c] = Vector3.Zero;
            SceneDb.ObjRot[c] = Quaternion.Identity;
            SceneDb.ObjScale[c] = 1f;
            DbAnim.ObjectCreated(_cameraObject);
            Camera = DbCamera.Create(_cameraObject);
            if (Camera.IsNull) throw new InvalidOperationException("Alloy camera allocation failed.");
            DbCamera.AttachToScene(Camera, Scene);
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    internal void Tile(int index, string resref, int elevation, int orientation, Vector3 first, Vector3 second)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)index >= (uint)_cells || (uint)orientation > 3)
            throw new InvalidDataException($"Invalid tile index {index} or orientation {orientation}.");
        if (!float.IsFinite(first.LengthSquared()) || !float.IsFinite(second.LengthSquared()))
            throw new InvalidDataException($"Invalid palette for tile {index}.");
        int x = index % _width, y = index / _width;
        if (TileBuild.At(Scene, x, y) >= 0)
            throw new InvalidDataException($"Duplicate tile {index} in area generation {Generation}.");

        if (!_models.TryGetValue(resref, out var model))
            model = LoadTileModel(resref.ToLowerInvariant());
        Vector3 pos = TileBuild.CellPos(x, y, elevation);
        if (!float.IsFinite(pos.Z)) throw new InvalidDataException($"Invalid elevation for tile {index}.");
        int tile = TileBuild.Place(Scene, model, pos, orientation, 0);
        if (tile < 0 || TileBuild.At(Scene, x, y) != tile || !SceneDb.Objects.Valid(SceneDb.TileObj[tile]))
            throw new InvalidOperationException($"Alloy failed to place tile {index} ({resref}).");
        TileBuild.SetTileLights(Scene, pos, first, second);
        if (++Count != _cells) return;

        // Finish the same production fold as a published view, including tile seam
        // stitching. The first draw can now use the real resident arena ranges.
        DbAnim.Settle();
        DbFeed.FoldFrame();
        MeshArena.Pump();
        VerifyTerrain();
        GrassField.HostSeal(Scene);
        Ready = true;
    }

    private ModelDef LoadModel(string name)
    {
        byte[] mdl = _resources.Read(name, 2002)
            ?? throw new FileNotFoundException($"Missing session model {name}.mdl.");
        ModelDef model = MdlParser.Parse(mdl, name, out string? error)
            ?? throw new InvalidDataException($"Cannot parse {name}.mdl. {error}");
        if (model.Refusals != 0)
            throw new InvalidDataException($"Incomplete model {name}.mdl. {model.RefusalNote}");
        model.Name = name; // ModelCache also keys parsed files by the requested resref.
        MtrFeed.Warm(model);
        _models.Add(name, model);
        TexRegistry.LoadInstalled(_resources, model);
        return model;
    }

    private ModelDef LoadTileModel(string name)
    {
        var model = LoadModel(name);

        // TileBuild.Walkmesh acquires this exact cache key for a separate invisible
        // floor. Its placement and reference counts belong to Alloy.
        string key = name + ModelFeed.WokSuffix;
        if (TileBuild.Plan(model).AabbNodes == 0 && ModelCache.FindModel(key) == null &&
            _resources.Read(name, 2016) is byte[] bytes)
        {
            ModelDef wok = MdlParser.Parse(bytes, name, out string? why)
                ?? throw new InvalidDataException($"Cannot parse {key}. {why}");
            wok.Name = key;
            ModelCache.InsertModel(wok);
            if (!ReferenceEquals(ModelCache.FindModel(key), wok))
                throw new InvalidOperationException($"Alloy failed to cache {key}.");
            _walkmeshes.Add(wok);
        }
        return model;
    }

    private void VerifyTerrain()
    {
        for (int i = 0; i < _cells; i++)
        {
            int tile = TileBuild.At(Scene, i % _width, i / _width);
            if (tile < 0 || !SceneDb.Objects.Valid(SceneDb.TileObj[tile]))
                throw new InvalidOperationException($"Missing Alloy tile {i}.");
            int o = SceneDb.TileObj[tile].Index;
            int first = SceneDb.ObjPartFirst[o], count = SceneDb.ObjPartCount[o];
            bool hasDraw = false;
            for (int p = first; p < first + count; p++)
            {
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0) continue;
                int slot = SceneDb.PartSlot[p];
                if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p ||
                    !MeshArena.Draw(DrawRecipe.Range(recipe), 0, out _, out _, out int indices, out _) || indices <= 0)
                    throw new InvalidOperationException($"Tile {i} part {p} is not resident in Alloy.");
                hasDraw = true;
            }
            if (!hasDraw && !SceneDb.TileBlank[tile])
                throw new InvalidOperationException($"Alloy staged no draw for tile {i}.");
        }
    }

    private bool _cameraReady;

    internal void SetCamera(Vector3 eye, Quaternion orientation, float fovy)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!float.IsFinite(eye.LengthSquared()) || !float.IsFinite(orientation.LengthSquared()) ||
            MathF.Abs(orientation.LengthSquared() - 1f) > .001f || !(fovy > 0f && fovy < 180f))
            throw new ArgumentException("Invalid world camera pose or field of view.");
        DbCamera.SetPosition(Camera, eye);
        DbCamera.SetOrientation(Camera, orientation);
        DbCamera.SetViewAngle(Camera, fovy);
        DbAnim.ComposeFor(_cameraObject);
        _cameraReady = true;
    }

    internal void PresentCamera(int nowMs, Vector3 wind)
    {
        if (!_cameraReady) throw new InvalidOperationException("Missing camera for this Alloy frame.");
        _cameraReady = false;
        SceneDb.CamFollow[Camera.Index] = _actors.TryGetValue(ControlledId, out var body) && body.Posed
            ? body.Root : default;
        AlloyRenderer.HostCamera(Camera, nowMs, _areaFlags, wind);
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Ready = false;
        GrassField.HostEnd(Scene);
        AlloyRenderer.ReleaseHostCamera();
        if (SceneDb.Cameras.Valid(Camera)) SceneDb.CamFollow[Camera.Index] = default;
        ClearActors();
        ClearLights();
        ClearAreaLights();
        ClearProps();
        if (SceneDb.Objects.Valid(_cameraObject))
        {
            DbAnim.ObjectRetired(_cameraObject);
            if (Camera.IsNull) SceneDb.Objects.Free(_cameraObject);
        }
        DbCamera.Destroy(Camera);
        if (SceneDb.Scenes.Valid(Scene))
        {
            TileBuild.SceneRevoke(Scene);
            if (SceneDb.SceneObjects[Scene.Index] is { Count: 0 })
                SceneDb.SceneObjects[Scene.Index] = null;
            DbScene.Destroy(Scene);
        }
        foreach (var model in _models.Values)
        {
            DrawRecipe.Forget(model);
            TileBuild.Forget(model);
        }
        foreach (var wok in _walkmeshes)
        {
            TileBuild.Forget(wok);
            if (ReferenceEquals(ModelCache.FindModel(wok.Name), wok)) ModelCache.Invalidate(wok.Name);
        }
        _models.Clear();
        _walkmeshes.Clear();
        DbAnim.Settle();
        DbFeed.FoldFrame();
    }
}
