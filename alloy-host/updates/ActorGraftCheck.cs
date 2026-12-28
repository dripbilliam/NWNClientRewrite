using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe void CheckGrafts(NewAurObjectFn factory, Body body, DbId scene)
    {
        static void Require(bool ok, string detail)
        {
            if (!ok) throw new InvalidDataException("CX equipment " + detail);
        }
        DbId wearer = body.Root;
        var models = body.Pieces.ToArray();
        var attached = CheckAttachmentLists(wearer, models, Require);
        Require(attached == (15, 1), $"unexpected installed armor {attached}");
        DbId[] Owned()
        {
            List<DbId> ids = [];
            foreach (var child in SceneDb.Pieces(wearer)) ids.Add(child);
            return ids.ToArray();
        }
        var owned = Owned();
        Require(owned.SequenceEqual(models.Skip(1).Take(attached.grafts).Reverse()), "wrong graft list");
        var input = CheckAppearanceData().GetProperty("cloak").GetProperty("together")[1];
        string model = input.GetProperty("model").GetString()!;
        string anchor = input.GetProperty("anchor").GetString()!;
        var def = SceneDb.ObjModel[models[1].Index]!;
        var shell = SceneDb.SceneFacade[scene.Index];
        var before = (SceneDb.Objects.Live, SceneDb.Parts.Live, CallbackList.Alive, ModelCache.RefsOf(def));
        void Refuse(string socket, string reason)
        {
            try
            {
                AppendPiece(factory, body, scene.Value, scene, shell, model, socket, 1, false, "", false, "", 0, true);
                throw new InvalidDataException("Accepted invalid CX graft.");
            }
            catch (InvalidDataException e) when (e.Message.StartsWith(reason, StringComparison.Ordinal)) { }
            Require(Owned().SequenceEqual(owned) && body.Pieces.SequenceEqual(models) &&
                CheckAttachmentLists(wearer, models, Require) == attached &&
                before == (SceneDb.Objects.Live, SceneDb.Parts.Live, CallbackList.Alive, ModelCache.RefsOf(def)),
                "changed owners after rejection " + socket);
        }
        Refuse("audit_bad_ankle", "CX refused actor ");
        Refuse(anchor, "Duplicate Alloy piece ");

        // Gob::Append searches the wearer's entire composition. Select a
        // socket CX identifies on an installed graft, outside the base rig.
        var nested = new Body();
        try
        {
            AppendPiece(factory, nested, scene.Value, scene, shell, SceneDb.ObjModel[wearer.Index]!.Name,
                "", 1, false, "", false, "", -1, false);
            AppendPiece(factory, nested, scene.Value, scene, shell, model, anchor, 1, false, "", false, "", 0, true);
            var parent = nested.Pieces[1];
            string socket = def.Nodes.Select(n => n.Name).First(name =>
                {
                    int p = ObjectSlots.PartByName(nested.Root, name);
                    return p >= 0 && SceneDb.PartObj[p] == parent;
                });
            string next = SceneDb.ObjModel[models[2].Index]!.Name;
            AppendPiece(factory, nested, scene.Value, scene, shell, next, socket, 1, false, "", false, "", 0, true);
            int child = nested.Pieces[2].Index;
            Require(SceneDb.PartObj[SceneDb.ObjAttachPart[child]] == parent &&
                SceneDb.ObjSeamAppendOwner[child] == nested.Root && SceneDb.ObjAttachTo[child] == nested.Root,
                "nested socket lost its wearer");
        }
        finally { FreePieces(nested); }
        Require(!nested.Pieces.Any(SceneDb.Objects.Valid) && Owned().SequenceEqual(owned) &&
            before == (SceneDb.Objects.Live, SceneDb.Parts.Live, CallbackList.Alive, ModelCache.RefsOf(def)),
            "nested release changed a surviving owner");
        Console.WriteLine($"CX grafts owned={attached.grafts} riders={attached.riders} missing=refused duplicate=retired nested=owned");
    }
}
