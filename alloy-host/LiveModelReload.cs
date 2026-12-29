using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int ReloadModels(int generation, byte** keys, int count, byte** materials, int materialCount,
        byte** textures, int textureCount)
    {
        bool applied = false;
        try
        {
            RequireOwner();
            if (_area == null) return 3;
            if (_area.Generation != generation)
                throw new InvalidOperationException("Model edit targets a stale area.");
            if (!_area.Ready) return 3;
            static string[] ReadKeys(byte** input, int size)
            {
                if (size < 0 || (size > 0 && input == null)) throw new ArgumentException("Missing reload keys.");
                var result = new string[size];
                for (int i = 0; i < size; i++)
                {
                    string name = Text(input[i]);
                    if (string.IsNullOrWhiteSpace(name)) throw new ArgumentException("Empty reload key.");
                    result[i] = name;
                }
                return result;
            }
            if (count == 0 && materialCount == 0) throw new ArgumentException("Missing model or material keys.");
            var models = ReadKeys(keys, count);
            var mtrs = ReadKeys(materials, materialCount);
            _area.ReloadModels(models, mtrs, ReadKeys(textures, textureCount), out applied);
            _log!.Info($"CX model reload {generation} [{string.Join(", ", models)}] MTR [{string.Join(", ", mtrs)}] {_area.ModelReload}");
            return 0;
        }
        catch (Exception error)
        {
            int failure = Fail(error);
            // A completed CX replacement cannot be rolled back by resetting
            // the source bytes. Distinguish it from a rejected direct probe.
            return applied ? 4 : failure;
        }
    }
}

internal sealed partial class LiveArea
{
    private int _reloads, _swaps, _tileSwaps, _staticSwaps, _walkSwaps;
    internal object ModelReload => new { calls = _reloads, swapped = _swaps, tiles = _tileSwaps,
        statics = _staticSwaps, walkmeshes = _walkSwaps, children = _tileReferences.Values.Sum(list => list.Count) };

    internal void ReloadModels(IReadOnlyCollection<string> keys, IReadOnlyCollection<string> materials,
        string[] textures, out bool applied)
    {
        applied = false;
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (!ReferenceEquals(ModelCache.Source, _resources) || !SceneDb.Scenes.Valid(Scene))
            throw new InvalidOperationException("No active model catalog.");

        if (textures.Any(name => !materials.Contains(name, StringComparer.OrdinalIgnoreCase)))
            throw new ArgumentException("A shared texture reset must name a changed material.");

        // Observe the records themselves. The service's total also includes
        // dynamic objects, add-ins and dependents of the edited resource.
        var before = new Dictionary<DbId, ModelDef>();
        for (int i = 1; i < SceneDb.Objects.High; i++)
            if (SceneDb.Objects.LiveAt(i) && SceneDb.ObjScene[i] == Scene &&
                SceneDb.HitObjStatic[i] && SceneDb.ObjModel[i] is { } model)
                before.Add(SceneDb.Objects.IdAt(i), model);

        var acquired = new List<ModelDef>();
        var resolve = PartTree.ResolveModel;
        var spawn = PartTree.OnReference;
        int swapped;
        Exception? referenceError = null;
        try
        {
            // CX can ask for a child after releasing the old parts but before
            // transferring the root hold. As on first placement, report a
            // failed lookup only once CX has finished publishing the tree.
            PartTree.OnReference = (owner, part, name) =>
            {
                try { CreateObjectReference(owner, part, name); }
                catch (Exception e) when (e is InvalidDataException or InvalidOperationException)
                {
                    referenceError ??= e;
                }
            };
            PartTree.ResolveModel = name =>
            {
                try
                {
                    var child = AcquireModel(name);
                    acquired.Add(child);
                    return child;
                }
                catch (Exception e) when (e is InvalidDataException or InvalidOperationException)
                {
                    referenceError ??= e;
                    return null;
                }
            };
            // CX probes and invalidates the source, expands dependencies,
            // replaces live owners and invalidates downstream records.
            if (materials.Count != 0)
            {
                // Process the changed catalog names before CX probes for tangent upgrades.
                // A server visual alias can change both types under the same resref.
                // Keep its texture and storm notifications in this same CX reset batch.
                if (textures.Length != 0)
                {
                    OwnedTextures.InvalidateWarm(textures);
#if NWNANALOG_STANDALONE
                    foreach (string name in textures) AreaLightInputs.ResetTexture(name);
#endif
                }
                TexRegistry.QueueResetMany(materials);
                TexLoad.InvalidateLoose();
                TexRegistry.FlushResets();
                applied = true;
            }
            swapped = ModelHotReload.Reload(keys, materials);
            applied |= swapped != 0;
            if (acquired.Count != 0 || (applied && _tileReferences.Count != 0))
                RefreshCellReferences();
        }
        finally
        {
            PartTree.ResolveModel = resolve;
            PartTree.OnReference = spawn;
            foreach (var child in acquired) ModelCache.Release(child);
        }

        // A rejected direct edit is removed from CX's work set. A return
        // count of zero alone can also mean a valid but unused model.
        foreach (string name in keys)
            if (ModelCache.FindModel(name) == null)
                throw new InvalidDataException($"CX refused the catalog replacement for {name}.");

        int tiles = 0, statics = 0, walks = 0;
        foreach (var (obj, previous) in before)
        {
            // CX can remove an external walkmesh when an MDL gains an AABB.
            if (!SceneDb.Objects.Valid(obj)) continue;
            int o = obj.Index;
            var current = SceneDb.ObjModel[o];
            if (ReferenceEquals(previous, current)) continue;
            if (current == null || SceneDb.ObjPartCount[o] == 0 ||
                !ReferenceEquals(ModelCache.FindModel(current.Name), current) || ModelCache.RefsOf(current) <= 0)
                throw new InvalidDataException($"Incomplete CX replacement of {previous.Name}.");
            if ((SceneDb.ObjFlags[o] & ObjFlag.Tile) != 0)
            {
                int t = TileBuild.At(Scene, SceneDb.ObjPos[o]);
                if (t < 0 || SceneDb.TileObj[t] != obj || !ReferenceEquals(SceneDb.TileModel[t], current))
                    throw new InvalidDataException($"Detached tile after reloading {previous.Name}.");
                tiles++;
            }
            else if (current.Name.EndsWith(ModelFeed.WokSuffix, StringComparison.OrdinalIgnoreCase)) walks++;
            else statics++;
        }
        _reloads++;
        _swaps += swapped;
        _tileSwaps += tiles;
        _staticSwaps += statics;
        _walkSwaps += walks;
        TexRegistry.CheckCatalogAccess();
        if (referenceError != null)
            throw new InvalidDataException($"Incomplete model reference during reload. {referenceError.Message}", referenceError);
    }

    // CX places one root node for each expansion. Rebind the host's
    // per-cell holds to those actual models before dropping the old holds.
    // Names alone cannot distinguish an invalidated definition from its successor.
    private void RefreshCellReferences()
    {
        var next = new Dictionary<int, List<ModelDef>>();
        try
        {
            for (int o = 1; o < SceneDb.Objects.High; o++)
            {
                if (!SceneDb.Objects.LiveAt(o) || SceneDb.ObjScene[o] != Scene || !SceneDb.HitObjStatic[o]) continue;
                int first = SceneDb.ObjPartFirst[o], end = first + SceneDb.ObjPartCount[o];
                for (int p = first + 1; p < end; p++)
                {
                    if (SceneDb.PartNode[p] != 0 || SceneDb.PartModel[p] is not { } child) continue;
                    int t = TileBuild.At(Scene, SceneDb.ObjPos[o]);
                    int cell = t >= 0 && SceneDb.TileIsBorder[t] ? -1 : SceneryReferenceOwner(SceneDb.ObjPos[o], t);
                    if (!next.TryGetValue(cell, out var list)) next.Add(cell, list = []);
                    if (!ModelCache.TryAddRef(child))
                        throw new InvalidDataException($"Lost tile reference to {child.Name}.");
                    list.Add(child);
                }
            }
            (_tileReferences, next) = (next, _tileReferences);
        }
        finally
        {
            foreach (var list in next.Values)
                foreach (var child in list) ModelCache.Release(child);
        }
    }
}
