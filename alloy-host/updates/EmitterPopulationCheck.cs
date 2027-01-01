using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.MdlCheck;

namespace CX.Alloy;

// Select this entry point on StartupCheck to isolate native record membership.
// No window, simulation tick or presentation. The eight independent instances
// share a model definition, as in the two-wizard effect fixture.
internal static class EmitterPopulationCheck
{
    private static ModelDef Read(KeyBif key, string name)
    {
        var data = key.Read(name, 2002) ?? throw new FileNotFoundException(name);
        var model = MdlParser.Parse(data, name, out var error) ?? throw new InvalidDataException(error);
        if (model.Refusals != 0) throw new InvalidDataException(model.RefusalNote);
        return model;
    }

    // The standalone installed-scene object admission, with one shared definition per resource.
    private static DbId Place(DbId scene, ModelDef model)
    {
        var obj = SceneDb.Objects.Alloc();
        if (obj.IsNull) throw new InvalidOperationException("No object record.");
        int o = obj.Index;
        DbFeed.InitObject(o);
        SceneDb.ObjKindOf[o] = ObjKind.Model;
        SceneDb.ObjModel[o] = model;
        SceneDb.ObjPos[o] = Vector3.Zero;
        SceneDb.ObjRot[o] = Quaternion.Identity;
        SceneDb.ObjScale[o] = 1;
        DbScene.JoinNew(scene, obj);
        if (!PartTree.Build(obj, model)) throw new InvalidDataException(model.Name);
        DbAnim.ObjectCreated(obj);
        DbAnim.ComposeFor(obj);
        return obj;
    }

    private static void Retire(DbId scene, DbId obj)
    {
        DbScene.Leave(scene, obj);
        DbAnim.ObjectRetired(obj);
        PartTree.Free(obj);
        SceneDb.ObjModel[obj.Index] = null;
        SceneDb.Objects.Free(obj);
    }

    private static void Shields(DbId brazier, HashSet<DbId> shields, string stage)
    {
        DbFeed.TakeFrame();
        EmitterSessionCheck.CheckPopulation(brazier, shields);
        int expected = 8 + shields.Count * 3;
        if (DbInputs.EmitterCount != expected)
            throw new InvalidDataException($"{stage} expected {expected} emitters, got {DbInputs.EmitterCount}.");
        Console.WriteLine($"CX {stage} shields={shields.Count} registered={DbInputs.EmitterCount}");
    }

    public static void Main(string[] args)
    {
        if (args.Length != 1) throw new ArgumentException("Supply the installed data/nwn_base.key.");
        ExtenderLog.MoveTo(NWNAnalog.AlloyHost.Program.ConfigureDirectories());
        RustHost.Attach(new ExtenderLog());
        RustHost.RequireStandaloneRecords();
        using var key = new KeyBif(args[0]);
        var scene = DbScene.Create("sceneWorldNWNAnalog");
        if (scene.IsNull) throw new InvalidOperationException("No scene.");
        SceneDb.SceneIsWorld[scene.Index] = true;
        var fire = Read(key, "plc_i05");
        var pottery = Read(key, "plc_x0_jar");
        var shield = Read(key, "vdr_eleshield");
        var brazier = Place(scene, fire);
        var jar = Place(scene, pottery);
        DbFeed.TakeFrame();
        EmitterSessionCheck.Check(brazier);
        var shields = new HashSet<DbId>();
        for (int i = 0; i < 8; i++) shields.Add(Place(scene, shield));
        Shields(brazier, shields, "added");
        Shields(brazier, shields, "steady");
        var removed = shields.First();
        Retire(scene, removed);
        shields.Remove(removed);
        Shields(brazier, shields, "removed");
        shields.Add(Place(scene, shield));
        if (shields.Contains(removed)) throw new InvalidDataException("Retired identity reused.");
        Shields(brazier, shields, "replaced");
        foreach (var obj in shields) Retire(scene, obj);
        DbFeed.TakeFrame();
        EmitterSessionCheck.Check(brazier);
        Retire(scene, jar);
        Retire(scene, brazier);
        DbFeed.TakeFrame();
        DrawRecipe.Forget(shield);
        DrawRecipe.Forget(pottery);
        DrawRecipe.Forget(fire);
        SceneDb.SceneIsWorld[scene.Index] = false;
        if (SceneDb.SceneObjects[scene.Index] is { Count: 0 }) SceneDb.SceneObjects[scene.Index] = null;
        DbScene.Destroy(scene);
        if (DbInputs.EmitterCount != 0 || SceneDb.Objects.Live != 0 || SceneDb.Parts.Live != 0)
            throw new InvalidDataException("Emitter scene failed to drain.");
        Console.WriteLine("CX emitter population released");
    }
}
