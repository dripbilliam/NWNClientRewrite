using System.Text.Json;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Read the mounted outfit, including its independently attached cloak.
internal static class ActorProgramCheck
{
    internal static void CheckCloak(DbId cape, JsonElement inputs, Action present)
    {
        var item = inputs.GetProperty("halfling").GetProperty("models")[1];
        var bitmap = item.GetProperty("bitmap").GetString()!;
        var stone = inputs.GetProperty("effects").GetProperty("351").GetString()!;
        var textures = new ActorProgramTextures();
        if (!SceneDb.Objects.Valid(cape) || SceneDb.ObjModel[cape.Index]?.Name != "pma0_cloak_001" ||
            bitmap != "cloak_010" || DbAnim.Grafted(cape.Index))
            throw new InvalidDataException("Wrong halfling cloak.");
        void Sample(string name)
        {
            WorldSessionCheck.WaitForCatalog();
            textures.Check();
            present();
            int count = 0;
            int first = SceneDb.ObjPartFirst[cape.Index];
            for (int p = first; p < first + SceneDb.ObjPartCount[cape.Index]; p++)
            {
                if (SceneDb.PartMeshDef[p] is not { Render: true } mesh) continue;
                int recipe = SceneDb.PartRecipe[p];
                var tex = SceneDb.PartTex(p, 0);
                if (recipe < 0 || SceneDb.PartMtr[p] != null || tex.IsNull ||
                    (int)tex.Value != SceneDb.PartTexId[p * PartSlots.Slots] ||
                    TexRegistry.ResrefOf(tex) != name || !TexRegistry.Resident(tex) || TexRegistry.Handle(tex) == 0 ||
                    (name == bitmap && TexRegistry.KindOf(tex) != TexKind.Plt))
                    throw new InvalidDataException($"Unexpected cloak binding {TexRegistry.ResrefOf(tex)} for {name}.");
                var map = DrawRecipe.Tex(recipe, 0);
                Console.WriteLine($"CX actor cloak mesh={mesh.Textures[0]} base={TexRegistry.StateOf(map)} sampled={name} material=none");
                ++count;
            }
            if (count == 0) throw new InvalidDataException("No visible halfling cloak mesh.");
        }
        Sample(bitmap);
        textures.Replace(cape, stone);
        Sample(stone);
        ActorProgramTextures.Restore(cape, bitmap, item.GetProperty("is_plt").GetBoolean());
        Sample(bitmap);
    }

    internal static Action Run(DbId[] pieces, JsonElement inputs, Action present)
    {
        var textures = new ActorProgramTextures();
        var plan = inputs.GetProperty("cloak").GetProperty("together");
        var effects = inputs.GetProperty("effects");
        string stone = effects.GetProperty("351").GetString()!, ice = effects.GetProperty("465").GetString()!;
        if (stone != "vdu_tex_stone" || ice != "vdu_tex_ice" || pieces.Length != plan.GetArrayLength())
            throw new InvalidDataException($"Unexpected installed effect inputs {stone}, {ice}.");

        IEnumerable<int> VisibleParts(DbId obj)
        {
            if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException("Lost an equipped actor piece.");
            int first = SceneDb.ObjPartFirst[obj.Index];
            for (int p = first; p < first + SceneDb.ObjPartCount[obj.Index]; p++)
                if (SceneDb.PartMeshDef[p] is { Render: true }) yield return p;
        }

        string[] Sample() => pieces.SelectMany(obj => VisibleParts(obj).Select(p =>
            $"{p}={TexRegistry.ResrefOf(SceneDb.PartTex(p, 0))}/{SceneDb.PartMtr[p]?.Name}")).ToArray();
        int[] Rows() => pieces.SelectMany(obj => Enumerable.Range(0, PltColors.Layers)
            .Select(n => (int)PltColors.Row(obj, n))).ToArray();
        var before = Sample();
        var rows = Rows();

        void Apply(string name)
        {
            foreach (var obj in pieces) textures.Replace(obj, name);
            if (!textures.Pending.SetEquals([pieces[0], pieces[^1]]))
                throw new InvalidDataException($"Unexpected program owners {textures.Pending.Count}, {string.Join(",", Sample())}.");
            WorldSessionCheck.WaitForCatalog();
            textures.Check();
            present();
            int grafts = 0, attached = 0;
            foreach (var obj in pieces)
            {
                foreach (int p in VisibleParts(obj))
                {
                    var tex = SceneDb.PartTex(p, 0);
                    if (!TexRegistry.Resident(tex) || TexRegistry.Handle(tex) == 0 || TexRegistry.ResrefOf(tex) != name ||
                        SceneDb.PartTexId[p * PartSlots.Slots] != (int)tex.Value)
                        throw new InvalidDataException($"Missing {name} on {SceneDb.ObjModel[obj.Index]?.Name}/{p}, {TexRegistry.ResrefOf(tex)} material={SceneDb.PartMtr[p]?.Name}.");
                    if (DbAnim.Grafted(obj.Index)) ++grafts;
                    else if (obj != pieces[0]) ++attached;
                }
            }
            if (grafts == 0 || attached == 0 || textures.Pending.Count != 0)
                throw new InvalidDataException("Missing equipped effect targets.");
            Console.WriteLine($"CX actor program {name} grafts={grafts} attached={attached} pending=0");
        }

        void Restore()
        {
            for (int i = 0; i < pieces.Length; i++)
            {
                var part = plan[i];
                ActorProgramTextures.Restore(pieces[i], part.GetProperty("bitmap").GetString()!,
                    part.GetProperty("is_plt").GetBoolean());
            }
        }

        foreach (string invalid in new[] { "", "../bad" })
        {
            try
            {
                textures.Replace(pieces[0], invalid);
                throw new InvalidOperationException("Accepted invalid program input.");
            }
            catch (InvalidDataException error) when (error.Message == "Invalid programmed texture.") { }
        }
        if (textures.Pending.Count != 0 || !before.SequenceEqual(Sample()))
            throw new InvalidDataException("Invalid program changed a mounted actor.");
        Apply(stone);
        Apply(ice);
        Restore();
        Apply(stone);
        Restore();
        void CheckRestored()
        {
            WorldSessionCheck.WaitForCatalog();
            textures.Check();
            present();
            if (!before.SequenceEqual(Sample()) || !rows.SequenceEqual(Rows()))
                throw new InvalidDataException("Changed appearance after effect withdrawal. " + string.Join(",", Sample()));
        }
        CheckRestored();

        const string missing = "no_such_vdu_48";
        foreach (var obj in pieces) textures.Replace(obj, missing);
        WorldSessionCheck.WaitForCatalog();
        try
        {
            textures.Check();
            throw new InvalidOperationException("A missing program texture reached presentation.");
        }
        catch (InvalidDataException error) when (error.Message.Contains($"'{missing}' is Failed")) { }
        Restore();
        CheckRestored();
        Apply(ice);
        Restore();
        CheckRestored();
        Console.WriteLine($"CX actor program restored=true rows={rows.Length} invalid=refused missing=failed recovered=true");

        // The inventory withdrawal retires these owners before their next presentation.
        foreach (var obj in pieces) textures.Replace(obj, ice);
        var held = SceneDb.PartTex(VisibleParts(pieces[^1]).First(), 0);
        if (textures.Pending.Count != 2 || TexRegistry.ResrefOf(held) != ice)
            throw new InvalidDataException("Missing pending texture at withdrawal.");
        return () =>
        {
            WorldSessionCheck.WaitForCatalog();
            textures.Check();
            if (textures.Pending.Count != 0 || pieces.Any(obj => SceneDb.Objects.Valid(obj)) ||
                TexRegistry.StateOf(held) is not (TexState.Free or TexState.Idle))
                throw new InvalidDataException($"Retained program owner or texture {TexRegistry.StateOf(held)}.");
            foreach (var obj in new[] { pieces[0], pieces[^1] })
            {
                try
                {
                    textures.Replace(obj, stone);
                    throw new InvalidDataException("Accepted a retired program owner.");
                }
                catch (InvalidOperationException error) when (error.Message == "Retired programmed texture owner.") { }
                try
                {
                    ActorProgramTextures.Restore(obj, "", false);
                    throw new InvalidDataException("Restored a retired program owner.");
                }
                catch (InvalidOperationException error) when (error.Message == "Retired programmed texture owner.") { }
            }
            Console.WriteLine("CX actor program retired=clean stale=refused");
        };
    }
}
