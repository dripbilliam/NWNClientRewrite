using System;
using System.IO;
using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

/// <summary>One server area generation on Alloy's world thread. The session owns the
/// catalog. Dispose the old area before starting the next grid.</summary>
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
    private bool _disposed;

    internal unsafe LiveArea(SessionCatalog resources, int generation, int width, int height, double transition)
    {
        ArgumentNullException.ThrowIfNull(resources);
        if (!ReferenceEquals(ModelCache.Source, resources) || !ReferenceEquals(TexRegistry.SessionSource, resources))
            throw new InvalidOperationException("An Alloy area must use its active CX resource catalog.");
        if (width <= 0 || height <= 0 || (long)width * height >= SceneDb.MaxTiles)
            throw new InvalidDataException($"Invalid Alloy tile grid {width}x{height}.");
        float step = (float)transition;
        if (!(step > 0) || !float.IsFinite(step))
            throw new InvalidDataException($"Invalid SET height transition {transition}.");

        Generation = generation;
        _resources = resources;
        _width = width;
        _cells = width * height;
        _directorTiles = new DirectorTile[_cells];
        _directorStep = step;
        nint shell = CreateScene($"sceneWorldNWNAnalog{generation}");
        Scene = Facade.SceneId(shell);
        try
        {
            // CNWCArea::LoadArea's InitBSP arguments. The SET elevation step
            // is independent of the horizontal cell size.
            ((delegate* unmanaged<nint, int, int, int, byte, float, void>)SceneSlots.Table[6])(
                RequireSceneFacade(), width, height, TileBuild.EngineRing, 1, TileBuild.TileSize);
            if (DbScene.World() != Scene) throw new InvalidOperationException("CX refused world scene initialization.");
            TileBuild.SetTileset(step);

            Camera = CreateWorldCamera(shell, $"NWNAnalogCamera{generation}");
            _cameraObject = SceneDb.CamObj[Camera.Index];
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    // Placement texture overrides are owned and released by CX. The original
    // placeholder name stays constant across changes and an empty row clears it.
    internal static void ApplyTileTexture(DbId scene, Vector3 pos, string texture)
    {
        if (TileBuild.At(scene, pos) < 0)
            throw new InvalidDataException("Tile texture targets an unplaced cell.");
        using var request = WorkTrace.Begin("resource.texture.tile", resource: texture.Length == 0 ? null : texture,
            result: texture.Length == 0 ? "clear" : "replace");
        TileBuild.ReplaceTileTexture(scene, pos, texture, TileBuild.ReplaceSlot);
    }

    internal unsafe void Tile(int index, string resref, int elevation, int orientation, Vector3 first, Vector3 second,
                       string replacement, int loop1, int loop2, int loop3)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)index >= (uint)_cells || (uint)orientation > 3)
            throw new InvalidDataException($"Invalid tile index {index} or orientation {orientation}.");
        CheckTilePalette(index, first, second);
        if ((uint)loop1 > 255 || (uint)loop2 > 255 || (uint)loop3 > 255)
            throw new InvalidDataException($"Invalid animation loop byte for tile {index}.");
        int x = index % _width, y = index / _width;
        if (TileBuild.At(Scene, x, y) >= 0)
            throw new InvalidDataException($"Duplicate tile {index} in area generation {Generation}.");

        Vector3 pos = TileBuild.CellPos(x, y, elevation);
        if (!float.IsFinite(pos.Z)) throw new InvalidDataException($"Invalid elevation for tile {index}.");
        using var cell = WorkTrace.Begin("render.tile.place", resource: resref, value: index);
        var model = AcquireModel(resref);
        try
        {
            int tile = PlaceTile(index, model, pos, orientation);
            if (TileBuild.Plan(model).AabbNodes == 0 &&
                ModelCache.FindModel(model.Name + ModelFeed.WokSuffix) == null && _resources.HasWalkmesh(model.Name))
                throw new InvalidDataException($"Alloy refused the active walkmesh for {model.Name}.");
            TileBuild.SetTileLights(Scene, pos, first, second);
            ApplyTileTexture(Scene, pos, replacement);
            StartTileLoops(tile, loop1, loop2, loop3);
            if (Count + 1 == _cells)
            {
                ((delegate* unmanaged<nint, void>)SceneSlots.Table[25])(RequireSceneFacade());
                // Seal once all cells have a verified resident draw.
                DbAnim.Settle();
                DbFeed.FoldFrame();
                MeshArena.Pump();
                VerifyTerrain();
                GrassField.HostSeal(Scene);
                Ready = true;
            }
            _directorTiles[index] = new(orientation, elevation, first, second, replacement, loop1, loop2, loop3);
            ++Count;
        }
        catch
        {
            RemovePlacement(index, pos);
            throw;
        }
        finally { ModelCache.Release(model); }
    }

    internal void DeleteTile(int index)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if ((uint)index >= (uint)_cells) throw new ArgumentOutOfRangeException(nameof(index));
        int x = index % _width, y = index / _width;
        if (TileBuild.At(Scene, x, y) < 0) return;
        RemovePlacement(index, TileBuild.CellPos(x, y, 0));
        Count--;
        Ready = false;
    }

    // One CX reference for the new placement. CX resolves, links and retains
    // the entire supermodel chain. A partial chain cannot animate correctly.
    private static ModelDef AcquireModel(string name)
    {
        using var request = WorkTrace.Begin("resource.model.acquire", resource: name);
        var counts = ModelCounts;
        ModelDef model = ModelCache.Acquire(name, out string? why)
            ?? throw new InvalidDataException($"Alloy refused {name}.mdl. {why}");
        try
        {
            TraceModelCounts(counts, model.Name);
            for (var current = model; current != null; current = current.Super)
            {
                RequireSupermodel(current);
                using var material = WorkTrace.Begin("resource.material.warm", resource: current.Name);
                MtrFeed.Warm(current);
            }
            return model;
        }
        catch
        {
            ModelCache.Release(model);
            throw;
        }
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

    internal void PreparePresentation(uint controlled, float delta)
    {
        RequireCompleteActors();
        ProgramTextures.Check();
        ControlledId = controlled;
        AdvanceEffects(controlled, delta);
    }

    private bool _cameraReady;
    internal bool HasSubmittedCamera => _cameraReady;
    internal bool CameraPresented { get; set; }
    internal bool WorldShown { get; set; }

    // Only a pending load can postpone admission. Failed and invalid textures
    // must still reach the panel's normal checks. CX resolves overrides and
    // recipes, including the current portrait and quickbar image.
    private readonly struct WaitingForImage : IPartSlots
    {
        public int At(int part, int slot)
        {
            var id = SceneDb.PartTex(part, slot);
            if (id.IsNull || TexRegistry.StateOf(id) != TexState.Loading) return 0;
            if (WorkTrace.Active)
                WorkTrace.Event("resource.texture.pending", resource: TexRegistry.ResrefOf(id),
                    value: SceneDb.PartObj[part].Value);
            return 1;
        }

        public void Done(DbId obj, int changed) { }
    }

    internal bool CanStreamTextures()
    {
        var pending = default(WaitingForImage);
        foreach (var obj in ProgramTextures.Pending)
            if (PartSlots.ForEach(obj, 0, grafts: true, ref pending) != 0)
            {
                LiveClient.FrameDrops?.TextureBlocked(FrameDropLog.TextureWait.Program);
                return false;
            }
        for (int s = 1; s < SceneDb.Scenes.High; ++s)
        {
            if (!SceneDb.Scenes.LiveAt(s) || SceneDb.SceneIsWorld[s] || SceneDb.SceneObjects[s] is not { } members)
                continue;
            for (int k = 0; k < members.Count; ++k)
                if (PartSlots.ForEach(members[k], 0, grafts: false, ref pending) != 0)
                {
                    LiveClient.FrameDrops?.TextureBlocked(FrameDropLog.TextureWait.NonWorld);
                    return false;
                }
        }
        return true;
    }

    internal void SetCamera(Vector3 eye, Quaternion orientation, float fovy)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!_followTarget.IsNull) throw new InvalidOperationException("CX follow owns this camera.");
        if (!float.IsFinite(eye.LengthSquared()) || !float.IsFinite(orientation.LengthSquared()) ||
            MathF.Abs(orientation.LengthSquared() - 1f) > .001f || !(fovy > 0f && fovy < 180f))
            throw new ArgumentException("Invalid world camera pose or field of view.");
        CameraPresented = false;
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
        if (_followTarget.IsNull) FollowCameraTarget(ControlledId);
        WorldShaderInputs.HostCamera(Camera, nowMs, _areaFlags, wind);
    }

    public unsafe void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        Ready = false;
        try
        {
            ReleaseShinyWater();
            _streamCheck?.Release();
            ReleaseCameraFollow();
            GrassField.HostEnd(Scene);
            WorldShaderInputs.ReleaseHostCamera(Camera);
            if (SceneDb.Cameras.Valid(Camera)) SceneDb.CamFollow[Camera.Index] = default;
            ClearEffectModels();
            ClearActionMarkers();
            ClearViewLights();
            ClearActors();
        }
        finally { EndPoses(); }
        ClearLights();
        RetireAreaFlames();
        ClearSkyModels();
        ClearAreaLights();
        EndInventory();
        ReleaseVideo();
        ReleaseKeys();
        ReleaseOptions();
        ReleaseDesktopNotices();
        RetirePartyPanel();
        ClearProps();
        if (SceneDb.Cameras.Valid(Camera))
        {
            WorldShaderInputs.UnbindWorldInputs(Camera);
            DestroySceneCamera(Camera);
            if (SceneDb.Cameras.Valid(Camera) || SceneDb.Objects.Valid(_cameraObject))
                throw new InvalidOperationException("CX retained a retired world camera or its embedded object.");
        }
        if (SceneDb.Scenes.Valid(Scene))
        {
            RetireExteriorStatics();
            DestroyScene(Scene);
        }
        foreach (var children in _tileReferences.Values)
            foreach (var child in children) ModelCache.Release(child);
        _tileReferences.Clear();
        DbAnim.Settle();
    }
}
