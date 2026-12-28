using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Anim;
using CX.Services.Camera;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class CharacterLodCheck
{
    // A server camera attachment can change the followed model without
    // changing the controlled creature supplied by this world.
    internal static bool Run(DbId camera, DbId player, DbId placement, Action present)
    {
        if (!PoseInputs.Live(player) || !ObjectSlots.Has(player, SeamFlag.Character) ||
            ObjectSlots.Has(placement, SeamFlag.Character))
            throw new InvalidDataException("Missing live player or independent camera target.");
        bool matched = true;
        foreach (DbId target in new[] { player, placement, player })
        {
            WindowFollow.BindStandalone(camera, target);
            try
            {
                LiveArea.AnimateScene(SceneDb.SceneFacade[SceneDb.CamScene[camera.Index].Index], .016f);
                PoseInputs.Check();
                present();
                var body = Records(player);
                var prop = Records(placement);
                Console.WriteLine($"CX player LOD attached={target != player} body={body} prop={prop} " +
                    $"gameCreature={CameraService.PlayerCreature() != 0}");
                if (PoseInputs.PlayerModel != Facade.ObjectShell(player) ||
                    SceneDb.CamFollow[camera.Index] != target || body.slots == 0 ||
                    body.characters != body.slots || body.players != body.slots ||
                    prop.slots == 0 || prop.players != 0 || prop.characters != 0)
                    matched = false;
            }
            finally { WindowFollow.ReleaseStandalone(camera); }
        }
        if (matched) Console.WriteLine("CX player LOD controlled=stable attachment=separate return=clean");
        return matched;
    }

    private static (int slots, int characters, int players) Records(DbId model)
    {
        int count = 0, characters = 0, players = 0;
        int first = SceneDb.ObjPartFirst[model.Index];
        for (int p = first; p < first + SceneDb.ObjPartCount[model.Index]; ++p)
        {
            int slot = SceneDb.PartSlot[p];
            if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
            ++count;
            AlloyRenderer.ClassifySlotCharacter(slot, out bool character, out bool player);
            if (character) ++characters;
            if (player) ++players;
        }
        return (count, characters, players);
    }
}
