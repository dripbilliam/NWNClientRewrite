using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static unsafe void CheckApproach(SeamRegistry registry, DbId scene, DbId camera, Action present)
    {
        var factory = (NewAurObjectFn)registry.Replacements.Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        var body = new Body();
        try
        {
            AppendCheckModels(factory, body, scene, CheckAppearanceData().GetProperty("cloak").GetProperty("together"), gui: false);
            CheckGrafts(factory, body, scene);
            DbId cloakId = body.Pieces[^1];
            int cloak = cloakId.Index;
            EquipSword(factory, scene, body);
            if (DbAnim.Grafted(cloak) || (SceneDb.ObjFlags[cloak] & ObjFlag.Static) != 0 ||
                SceneDb.ObjAttachTo[cloak] != body.Root || SceneDb.ObjModel[cloak]?.Name != "pmh0_cloak_002")
                throw new InvalidDataException("Missing independently attached cloak.");

            // Keep the view fixed through the entire crossing. CX owns the
            // attachment transforms, dirty marks, bounds and draw decisions.
            DbCamera.SetPosition(camera, new(5, 5, 6));
            DbCamera.SetOrientation(camera, Quaternion.Identity);
            DbCamera.SetViewAngle(camera, 60);
            PoseBody(body, new(29, 5, 0), Quaternion.Identity);
            present();
            long mark = SceneDb.Objects.MarkAt(cloak);
            PoseBody(body, new(25, 5, 0), Quaternion.Identity);
            if (SceneDb.Objects.MarkAt(cloak) == mark || (SceneDb.Objects.DirtyAt(cloak) & Dirty.Xform) == 0)
                throw new InvalidDataException("CX lost the independent rider on a large move.");
            present();
            var outside = OutfitRecords(body.Pieces, camera);
            if (outside.seated < 2 || outside.inView != 0 || outside.stale != 0)
                throw new InvalidDataException($"Expected offscreen CX grafts, got {outside}.");

            mark = SceneDb.Objects.MarkAt(cloak);
            Vector3 start = SceneDb.ObjWorld[cloak].Translation;
            PoseBody(body, new(24.95f, 5, 0), Quaternion.Identity);
            if (SceneDb.Objects.MarkAt(cloak) != mark || SceneDb.ObjWorld[cloak].Translation == start)
                throw new InvalidDataException("Expected CX to carry small motion without a new mark.");
            present();
            bool carried = false;
            for (int i = 1; i <= 6; ++i)
            {
                mark = SceneDb.Objects.MarkAt(cloak);
                PoseBody(body, new(24.95f - i * .1f, 5, 0), Quaternion.Identity);
                carried |= SceneDb.Objects.MarkAt(cloak) != mark && (SceneDb.Objects.DirtyAt(cloak) & Dirty.Xform) != 0;
                present();
            }
            if (!carried)
                throw new InvalidDataException("CX missed accumulated offscreen movement.");
            for (int x = 24; x >= 5; --x)
            {
                PoseBody(body, new(x, 5, 0), Quaternion.Identity);
                present();
            }
            var arrived = OutfitRecords(body.Pieces, camera);
            int receivers = CheckWearer(body);
            var rider = OutfitRecords([cloakId], camera, grafts: false);
            if (rider.seated < 1 || rider.submitted != rider.seated || rider.inView != rider.seated || rider.stale != 0)
                throw new InvalidDataException($"CX cloak {rider}.");
            if (arrived.inView != arrived.seated || arrived.seated != outside.seated || arrived.submitted != arrived.seated || arrived.stale != 0)
                throw new InvalidDataException($"CX approach {outside} to {arrived}.");
            mark = SceneDb.Objects.MarkAt(cloak);
            PoseBody(body, new(5, 5, 0), Quaternion.CreateFromAxisAngle(Vector3.UnitZ, MathF.PI / 2));
            if (SceneDb.Objects.MarkAt(cloak) == mark || (SceneDb.Objects.DirtyAt(cloak) & Dirty.Xform) == 0)
                throw new InvalidDataException("CX missed the attached rider turn.");
            present();
            if (OutfitRecords(body.Pieces, camera) != arrived || OutfitRecords([cloakId], camera, grafts: false) != rider ||
                CheckWearer(body) != receivers)
                throw new InvalidDataException("Lost attachments on turn.");
            Console.WriteLine($"CX kind wearer=1 armor=15 cloak=1 sword=3 receivers={receivers} turn=stable");
            Console.WriteLine($"CX outfit outside={outside.inView} arrived={arrived.submitted}/{arrived.seated} stale=0 cloak={rider.submitted} carried,travel,turn");
        }
        finally { FreePieces(body); }
        present();
        if (body.Pieces.Any(SceneDb.Objects.Valid)) throw new InvalidDataException("Retained an attached model.");
        var before = (SceneDb.Objects.MarkClock, SceneDb.Objects.DirtyMark);
        SceneDb.Touch(body.Pieces[^1], Dirty.Xform);
        if ((SceneDb.Objects.MarkClock, SceneDb.Objects.DirtyMark) != before)
            throw new InvalidDataException("CX admitted a withdrawn movement.");
        Console.WriteLine($"CX outfit retired={body.Pieces.Count} stale=refused");
        CheckNonCreatures(factory, scene, present);
        CheckCharacterLight(factory, scene, present);
    }
}
