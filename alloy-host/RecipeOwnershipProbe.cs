using System.Numerics;
using CX.Alloy.Mdl;

namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    // TakeFrame consumes process-wide dirty lists. Only the isolated, headless
    // catalog check can run this. The recipe is the only texture acquirer.
    internal static void CheckRecipeOwners()
    {
        const string name = "nwa_recipe", bitmap = "auditpixel";
        static void Require(bool condition, string step)
        {
            if (!condition) throw new InvalidOperationException($"CX recipe ownership failed at {step}.");
        }
        static int References(TexId id)
        {
            lock (_lock) return Valid(id) ? cxrs_tex_slot_refs(_tbl, id.Index) : -1;
        }

        if (SessionSource is not SessionCatalog catalog || _log == null)
            throw new InvalidOperationException("Missing attached recipe probe catalog.");
        CheckCatalogQueuesIdle();
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 &&
                ModelCache.Resident == 0, "isolated database");
        Require(Forget(bitmap), "release prior pixel fixture");
        DrawRecipe.Attach();
        PartTree.Attach(_log);
        var mesh = new MeshDef
        {
            Positions = [Vector3.Zero, Vector3.UnitX, Vector3.UnitY],
            Normals = [Vector3.UnitZ, Vector3.UnitZ, Vector3.UnitZ],
            Indices = [0, 1, 2], BMax = new(1, 1, 0), Radius = 1.5f,
        };
        mesh.Uv[0] = [Vector2.Zero, Vector2.UnitX, Vector2.UnitY];
        mesh.Textures[0] = bitmap;
        var model = new ModelDef
        {
            Name = name, BMax = mesh.BMax, Radius = mesh.Radius,
            Nodes = [
                new() { Name = "root", Index = 0, Parent = -1, Kind = NodeKind.Dummy, Children = [1] },
                new() { Name = "face", Index = 1, Parent = 0, Kind = NodeKind.TriMesh, Mesh = mesh },
            ],
        };
        model.NodeByName["root"] = 0;
        model.NodeByName["face"] = 1;

        DbId scene = default, first = default, second = default;
        int Build(ref DbId obj)
        {
            obj = SceneDb.Objects.Alloc();
            Require(!obj.IsNull, "object allocation");
            int o = obj.Index;
            DbFeed.InitObject(o);
            SceneDb.ObjKindOf[o] = ObjKind.Model;
            SceneDb.ObjModel[o] = ModelCache.Acquire(name);
            Require(ReferenceEquals(SceneDb.ObjModel[o], model), "model acquisition");
            SceneDb.ObjRot[o] = Quaternion.Identity;
            SceneDb.ObjScale[o] = 1;
            SceneDb.ObjSphere[o] = new Vector4(Vector3.Zero, model.Radius);
            DbScene.JoinNew(scene, obj);
            Require(PartTree.Build(obj, model) && SceneDb.ObjPartCount[o] == 2, "part tree");
            int root = SceneDb.ObjPartFirst[o];
            SceneDb.ObjWorld[o] = SceneDb.PartWorld[root] = SceneDb.PartWorld[root + 1] = Matrix4x4.Identity;
            SceneDb.Touch(obj, Dirty.Xform);
            return root + 1;
        }
        static void Drop(ref DbId obj)
        {
            if (obj.IsNull) return;
            int o = obj.Index;
            ModelDef? held = SceneDb.ObjModel[o];
            DbScene.ObjectDied(obj);
            CX.Alloy.Seam.ObjectTex.Free(obj);
            PartTree.Free(obj);
            SceneDb.ObjModel[o] = null;
            SceneDb.Objects.Free(obj);
            obj = default;
            if (held != null) ModelCache.Release(held);
        }

        long? budget = ModelCache.BudgetOverride;
        long over = ModelCache.OverReleases, orphaned = DrawRecipe.RetiredInUse;
        long acquired = _acquires, uploaded = _uploads;
        int reads = catalog.RasterReads;
        try
        {
            ModelCache.BudgetOverride = 1 << 20; // Keep the idle model until explicit eviction.
            scene = DbScene.Create("sceneWorldNWARecipe");
            Require(!scene.IsNull, "scene allocation");
            SceneDb.SceneIsWorld[scene.Index] = true;
            ModelCache.InsertModel(model);
            int a = Build(ref first), b = Build(ref second);
            Require(ModelCache.RefsOf(model) == 2 && _acquires == acquired, "two placements without preload");
            DbFeed.TakeFrame();
            int recipe = SceneDb.PartRecipe[a];
            Require(recipe >= 0 && recipe == SceneDb.PartRecipe[b] && DrawRecipe.Held(recipe), "shared recipe");
            TexId pixel = DrawRecipe.Tex(recipe, 0);
            Require(References(pixel) == 1 && InFlight == 1 && FastInFlight == 0, "one recipe reference and job");
            Job job = TakeRecipeResult();
            try
            {
                lock (_lock)
                    Require(job.Id == pixel && job.Resref == bitmap && CurrentImage(pixel, job.Revision), "worker owner");
                Require(job.Kind == TexKind.Plain && job.Why == null && job.Bytes == 4 && job.Data != null &&
                        new ReadOnlySpan<byte>(job.Data, 4).SequenceEqual(new byte[] { 140, 70, 30, 255 }), "worker pixels");
            }
            finally { Recycle(job); }
            CheckCatalogQueuesIdle();

            Drop(ref first);
            DbFeed.TakeFrame();
            Require(ModelCache.RefsOf(model) == 1 && SceneDb.PartRecipe[b] == recipe && DrawRecipe.Held(recipe) &&
                    DrawRecipe.Tex(recipe, 0) == pixel && References(pixel) == 1 && !Forget(bitmap), "surviving placement");
            Drop(ref second);
            DbFeed.TakeFrame();
            Require(ModelCache.Idle(model) && DrawRecipe.Held(recipe) && References(pixel) == 1, "idle cache ownership");
            Require(ModelCache.Invalidate(name) && !ModelCache.Holds(model) && !DrawRecipe.Held(recipe) &&
                    References(pixel) == 0 && StateOf(pixel) == TexState.Idle && Forget(bitmap) && !Valid(pixel),
                    "eviction releases the last texture reference");
            Require(ModelCache.OverReleases == over && DrawRecipe.RetiredInUse == orphaned &&
                    _acquires == acquired + 1 && catalog.RasterReads == reads + 1 && _uploads == uploaded,
                    "one catalog read, no duplicate pins, uploads or premature eviction");
        }
        finally
        {
            ModelCache.BudgetOverride = budget;
            Drop(ref second);
            Drop(ref first);
            DbFeed.TakeFrame();
            if (ReferenceEquals(ModelCache.FindModel(name), model)) ModelCache.Invalidate(name);
            if (SceneDb.Scenes.Valid(scene))
            {
                SceneDb.SceneIsWorld[scene.Index] = false;
                DbScene.Destroy(scene);
                SceneDb.Scenes.TakeDirty();
            }
            // An assertion may have failed between staging and receiving the job.
            while (true)
            {
                lock (_gate) if (_pending == 0) break;
                Recycle(TakeRecipeResult());
            }
        }
        Require(ModelCache.Resident == 0 && SceneDb.Scenes.Live == 0 && SceneDb.Objects.Live == 0 &&
                SceneDb.Parts.Live == 0 && DbFeed.Retrying == 0 && DbGrid.Filed == 0, "retired owners");
        CheckCatalogQueuesIdle();
    }

    private static Job TakeRecipeResult()
    {
        long deadline = Environment.TickCount64 + 5000;
        while (true)
        {
            lock (_gate)
            {
                if (_out.Count != 0)
                {
                    _pending--;
                    return _out.Dequeue();
                }
            }
            if (Environment.TickCount64 >= deadline) throw new TimeoutException("CX recipe decode timed out.");
            Thread.Sleep(1);
        }
    }
}
