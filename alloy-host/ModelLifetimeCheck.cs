using System.Collections.Concurrent;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

// Opt-in for profiled live sessions and offscreen checks. Keep weak identities
// across cache eviction, including when a new model has reused the same name.
internal sealed class ModelLifetimeCheck
{
    private readonly ConcurrentQueue<WeakReference<ModelDef>> _parsed = new();

    private readonly HashSet<TexId> _textures = new();
    private readonly long _over = ModelCache.OverReleases;
    private readonly int _inUse = DrawRecipe.RetiredInUse, _twice = DrawRecipe.DoubleRetire;
    private long _meshOwners;
    private int _objects, _references;

    // Observe value IDs only. Holding a texture here would change the test.
    // A detached texture disappears from name lookup but stays Valid until
    // its last release. Count it even when its recipe has gone away.
    internal void ObserveScene(DbId scene)
    {
        _meshOwners = MeshArena.Holders;
        _objects = SceneDb.Objects.Live;
        _references = TexRegistry.CountOwners().References;
        var members = DbScene.Members(scene);
        for (int i = 0; i < members.Count; ++i)
        {
            int o = members[i].Index;
            int first = SceneDb.ObjPartFirst[o], end = first + SceneDb.ObjPartCount[o];
            for (int p = first; p < end; ++p)
            {
                int recipe = SceneDb.PartRecipe[p];
                for (int s = 0; s < PartSlots.Slots; ++s)
                {
                    ObserveTexture(SceneDb.PartTex(p, recipe, s));
                }
                if (recipe < 0) continue;
                for (int s = 0; s < DrawRecipe.TexSlots; ++s)
                {
                    ObserveTexture(DrawRecipe.Tex(recipe, s));
                }
            }
        }
    }

    internal void ObserveTexture(TexId id)
    {
        if (TexRegistry.Valid(id)) _textures.Add(id);
    }

    internal int ValidTextures => _textures.Count(TexRegistry.Valid);

    internal object AfterModuleEdge(SessionCatalog? source) => new
    {
        sourcesBound = source != null && ReferenceEquals(ModelCache.Source, source) &&
            ReferenceEquals(TexRegistry.SessionSource, source),
        objectsBefore = _objects, meshOwnersBefore = _meshOwners, textureReferencesBefore = _references,
        observedTextures = _textures.Count, validTextures = ValidTextures,
        scenes = SceneDb.Scenes.Live, cameras = SceneDb.Cameras.Live, lights = SceneDb.Lights.Live,
        objects = SceneDb.Objects.Live, parts = SceneDb.Parts.Live, slots = PartTree.HeldSlots,
        tiles = SceneDb.Tiles.Live, textureBytes = TexRegistry.HeldBytes, recipes = DrawRecipe.Count, meshOwners = MeshArena.Holders,
        chartOffers = MeshChart.Offered, chartJobs = MeshChart.InFlight,
        overReleases = ModelCache.OverReleases - _over, retiredInUse = DrawRecipe.RetiredInUse - _inUse,
        doubleRetires = DrawRecipe.DoubleRetire - _twice
    };

    internal void Observe(ModelDef model) => _parsed.Enqueue(new(model));

    internal string[] Held(out int cached)
    {
        cached = 0;
        List<string> held = [];
        foreach (var item in _parsed)
            if (item.TryGetTarget(out var model) && ModelCache.Holds(model))
            {
                ++cached;
                int refs = ModelCache.RefsOf(model);
                if (refs != 0) held.Add($"{model.Name}({refs})");
            }
        return held.ToArray();
    }
}
