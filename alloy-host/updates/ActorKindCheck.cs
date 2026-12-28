using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using NWNAnalog.Upgrade;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe void EquipSword(NewAurObjectFn factory, DbId scene, Body body)
    {
        var hand = CheckAppearanceData().GetProperty("6/16/1");
        foreach (var model in PreviewViewportCheck.SwordParts)
            AppendPiece(factory, body, scene.Value, scene, SceneDb.SceneFacade[scene.Index], model,
                hand.GetProperty("anchor").GetString()!, hand.GetProperty("scale").GetSingle(),
                false, "", false, "", 0, false);
    }

    private static void KindCheck(bool ok, string detail)
    {
        if (!ok) throw new InvalidDataException("CX type " + detail);
    }

    private static int CheckWearer(Body body)
    {
        long before = SceneDb.Objects.MarkAt(body.Root.Index);
        SetExternalKind(Facade.ObjectShell(body.Root), EngineLayout.GobKindCreature);
        KindCheck(SceneDb.Objects.MarkAt(body.Root.Index) == before, "changed on repeated assignment");
        KindCheck(CheckAttachmentLists(body.Root, body.Pieces, KindCheck) == (15, 4), "sword rider count");
        foreach (var piece in body.Pieces.TakeLast(4))
            CheckCreatureReceivers(body.Root, [piece], KindCheck);
        return CheckCreatureReceivers(body.Root, body.Pieces, KindCheck);
    }

    private static unsafe void CheckNonCreatures(NewAurObjectFn factory, DbId scene, Action present)
    {
        foreach (var (name, kind, scale) in new[] {
            (PreviewViewportCheck.SwordParts[0], 0, 1f), ("plc_a08", EngineLayout.GobKindPlaceable, 1f),
            ("t_door01", 10, 1.25f) })
        {
            var body = new Body { IsItem = true };
            try
            {
                AppendPiece(factory, body, scene.Value, scene, SceneDb.SceneFacade[scene.Index],
                    name, "", scale, false, "", false, "", -1, false);
                if (kind != 0) SetPlacementKind(body.Root, kind);
                PoseBody(body, new(5, 5, 0), Quaternion.Identity);
                present();
                var root = body.Root;
                var shell = Facade.ObjectShell(root);
                KindCheck(((delegate* unmanaged<nint, int>)GobSlot(shell, 33))(shell) == kind &&
                    new CX.Engine.Gob(shell).ExternalType == kind &&
                    ((SceneDb.ObjFlags[root.Index] & ObjFlag.Placeable) != 0) == (kind == EngineLayout.GobKindPlaceable),
                    "wrong placement type " + name);
                CheckCreatureReceivers(default, body.Pieces, KindCheck);
            }
            finally { FreePieces(body); }
            present();
            KindCheck(!SceneDb.Objects.Valid(body.Root), "owner retained " + name);
        }
        Console.WriteLine("CX kind loose=0 chest=9 door=10 creature=none retired=clean");
    }
}
