using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.MdlCheck;

namespace CX.Alloy;

// EmitterStockCheck and the StartupCheck entry point use the same record probe.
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

    // Use the same database admission and one shared definition per resource.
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

    // The normal record fold publishes membership. Count the installed nodes
    // even when waiting for a detonation or when particle drawing is disabled.
    internal static int CheckPopulation(DbId brazier, HashSet<DbId>? shields = null, DbId jar = default)
    {
        if (!SceneDb.Objects.Valid(brazier) || !SceneDb.Scenes.Valid(SceneDb.ObjScene[brazier.Index]))
            throw new InvalidDataException("Missing installed brazier or scene.");
        var scene = SceneDb.ObjScene[brazier.Index];
        var owners = new Dictionary<DbId, HashSet<int>>();
        var parts = DbInputs.EmitterParts;
        for (int k = 0; k < DbInputs.EmitterCount; ++k)
        {
            if (!DbInputs.Emitter(k, out var emitter) || parts[k] != emitter.Part || !SceneDb.Objects.Valid(emitter.Obj))
                throw new InvalidDataException($"Stale folded emitter {k}.");
            var owner = emitter.Obj;
            if (SceneDb.ObjScene[owner.Index] != scene) continue;
            if (!owners.TryGetValue(owner, out var nodes)) owners.Add(owner, nodes = []);
            int part = emitter.Part;
            if ((uint)(part - SceneDb.ObjPartFirst[owner.Index]) >= (uint)SceneDb.ObjPartCount[owner.Index])
                throw new InvalidDataException($"Foreign emitter part {owner.Value}/{part}.");
            int node = SceneDb.PartNode[part];
            var model = SceneDb.ObjModel[owner.Index];
            if (!emitter.Enabled || model == null || SceneDb.PartModel[part] != model ||
                (uint)node >= (uint)model.Nodes.Length || model.Nodes[node].Kind != NodeKind.Emitter ||
                emitter.Def == null || emitter.Def != model.Nodes[node].Emitter || !nodes.Add(node))
                throw new InvalidDataException($"Invalid or repeated world emitter {owner.Value}/{part}/{node}.");
        }
        if (owners.Count != 2 + (shields?.Count ?? 0) || !owners.ContainsKey(brazier) ||
            (!jar.IsNull && !owners.ContainsKey(jar)) ||
            (shields != null && !shields.All(owners.ContainsKey)))
            throw new InvalidDataException($"Unexpected world emitter owners ({owners.Count}).");
        foreach (var (owner, nodes) in owners)
        {
            var model = SceneDb.ObjModel[owner.Index]!;
            var (name, expected) = owner == brazier ? ("plc_i05", 5) :
                shields?.Contains(owner) == true ? ("vdr_eleshield", 3) : ("plc_x0_jar", 3);
            int authored = model.Nodes.Count(n => n.Kind == NodeKind.Emitter && n.Emitter != null);
            if (model.Name != name || authored != expected || nodes.Count != expected)
                throw new InvalidDataException($"Expected {name} x{expected}, got {model.Name} owner={owner.Value} authored={authored} folded={nodes.Count}.");
            Console.WriteLine($"CX emitter owner={owner.Value} scene={scene.Value} model={name} authored={authored} folded={nodes.Count}");
        }
        return owners[brazier].Count;
    }

    public static void Main(string[] args)
    {
        if (args.Length != 1) throw new ArgumentException("Supply the installed data/nwn_base.key.");
#if NWNANALOG_STANDALONE
        ExtenderLog.MoveTo(NWNAnalog.AlloyHost.Program.ConfigureDirectories());
        RustHost.Attach(new ExtenderLog());
        RustHost.RequireStandaloneRecords();
#else
        var log = new ExtenderLog();
        string profile = Path.Combine(AppContext.BaseDirectory, "emitter-profile");
        string logs = Path.Combine(profile, "logs");
        if (!UserFolders.Settle(k => k == "LOGS" ? logs : null, profile, logs, log, ExtenderLog.MoveTo))
            throw new InvalidOperationException("Failed to isolate CX logs.");
        RustHost.Attach(log);
#endif
        using var key = new KeyBif(args[0]);
        if (DbInputs.EmitterCount != 0 || SceneDb.Objects.Live != 0 || SceneDb.Parts.Live != 0)
            throw new InvalidOperationException("Expected an empty emitter database.");
        uint revision = DbInputs.EmitterRev;
        var scene = DbScene.Create("sceneWorldNWNAnalog");
        if (scene.IsNull) throw new InvalidOperationException("No scene.");
        SceneDb.SceneIsWorld[scene.Index] = true;
        var fire = Read(key, "plc_i05");
        var pottery = Read(key, "plc_x0_jar");
        var shield = Read(key, "vdr_eleshield");
        var brazier = Place(scene, fire);
        var jar = Place(scene, pottery);
        var shields = new HashSet<DbId>();
        // Compare deltas across the entire admission or withdrawal, including
        // any immediate release. Steady membership cannot hide re-registration.
        void Fold(string stage, int expectedCount, uint expectedChanges)
        {
            DbFeed.TakeFrame();
            uint changes = unchecked(DbInputs.EmitterRev - revision);
            revision = DbInputs.EmitterRev;
            if (DbInputs.EmitterCount != expectedCount || changes != expectedChanges || DbInputs.Spilled != 0)
                throw new InvalidDataException($"{stage} expected {expectedCount} emitters and {expectedChanges} changes, " +
                    $"got {DbInputs.EmitterCount} and {changes}, spilled {DbInputs.Spilled}.");
            if (expectedCount != 0) CheckPopulation(brazier, shields, jar);
            Console.WriteLine($"CX {stage} shields={shields.Count} registered={DbInputs.EmitterCount} changes={changes}");
        }

        Fold("base", 8, 8);
        for (int i = 0; i < 8; i++) shields.Add(Place(scene, shield));
        Fold("added", 32, 24);
        Fold("steady", 32, 0);
        var removed = shields.First();
        Retire(scene, removed);
        shields.Remove(removed);
        Fold("removed", 29, 3);
        shields.Add(Place(scene, shield));
        if (SceneDb.Objects.Valid(removed) || shields.Contains(removed))
            throw new InvalidDataException("Retired identity reused.");
        Fold("replaced", 32, 3);
        foreach (var obj in shields) Retire(scene, obj);
        shields.Clear();
        Fold("unshielded", 8, 24);
        Retire(scene, jar);
        Retire(scene, brazier);
        Fold("drained", 0, 8);
        DrawRecipe.Forget(shield);
        DrawRecipe.Forget(pottery);
        DrawRecipe.Forget(fire);
        SceneDb.SceneIsWorld[scene.Index] = false;
        if (SceneDb.SceneObjects[scene.Index] is { Count: 0 }) SceneDb.SceneObjects[scene.Index] = null;
        DbScene.Destroy(scene);
        if (DbInputs.EmitterCount != 0 || SceneDb.Objects.Live != 0 || SceneDb.Parts.Live != 0 ||
            SceneDb.Scenes.Valid(scene))
            throw new InvalidDataException("Emitter scene failed to drain.");
        Console.WriteLine("CX emitter population released");
    }
}
