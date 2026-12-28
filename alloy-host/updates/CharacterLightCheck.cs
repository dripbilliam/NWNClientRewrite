using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The vision effect is dynamic in its own right on v0.18.6. Use the
    // installed jar's authored light to isolate the carrier's designation.
    private static unsafe void CheckCharacterLight(NewAurObjectFn factory, DbId scene, Action present)
    {
        nint world = SceneDb.SceneFacade[scene.Index];
        DbId owner = default, twin = default, jar = default;
        DbId Create(ReadOnlySpan<byte> name)
        {
            nint shell;
            fixed (byte* key = name) shell = factory(key, null, 0);
            var obj = Facade.ObjectId(shell);
            KindCheck(SceneDb.Objects.Valid(obj), "missing installed character control");
            return obj;
        }

        nint light = 0;
        void Observe(DbId parent, bool carried)
        {
            int previous = DbAnim.RatePlayerRoot;
            AnimateScene(world, .016f);
            present();
            Console.WriteLine($"CX character carrier={owner.Index} jar={jar.Index} carried={carried} rate={previous}->{DbAnim.RatePlayerRoot}");
            KindCheck(SceneDb.ObjAttachTo[jar.Index] == parent && SceneDb.ObjScene[jar.Index] == scene &&
                !ObjectSlots.Has(jar, SeamFlag.Character) && !ObjectSlots.Has(twin, SeamFlag.Character) &&
                (SceneDb.ObjFlags[owner.Index] & ObjFlag.Creature) == 0, "independent carrier flags");
            int found = 0;
            for (int k = 0; k < DbInputs.LightCount; ++k)
            {
                if (!DbInputs.Light(k, out var lamp) || lamp.Obj != jar) continue;
                if (light == 0) light = lamp.Id;
                KindCheck(lamp.Enabled && lamp.Radius > 0 && lamp.Static != carried && lamp.Id == light,
                    $"jar carried={carried} id={lamp.Id} static={lamp.Static} enabled={lamp.Enabled} settled={DbAnim.Settled(jar)}");
                ++found;
            }
            KindCheck(found == 1, $"expected one authored jar light, found {found}");
            int slots = 0;
            int first = SceneDb.ObjPartFirst[jar.Index];
            for (int p = first; p < first + SceneDb.ObjPartCount[jar.Index]; ++p)
            {
                int slot = SceneDb.PartSlot[p];
                if (!AlloyRenderer.DbSlot(slot) || AlloyRenderer._oDbPart[slot] != p) continue;
                AlloyRenderer.ClassifySlotCharacter(slot, out bool character, out bool player);
                KindCheck(!player && character == carried, $"character-only equipment LOD carried={carried} character={character} player={player} root={SceneDb.ObjRunRoot[jar.Index].Index}");
                ++slots;
            }
            KindCheck(slots > 0, "missing jar draw record");
        }

        try
        {
            owner = Create("pmh0\0"u8);
            twin = Create("pmh0\0"u8);
            jar = Create("plc_x0_jar\0"u8);
            nint shell = Facade.ObjectShell(owner);
            KindCheck(ReferenceEquals(SceneDb.ObjModel[owner.Index], SceneDb.ObjModel[twin.Index]) &&
                !ObjectSlots.Has(owner, SeamFlag.Character), "independent model instances");
            ObjectSlots.JoinScene(owner, shell, scene, world);
            PoseRoot(owner, new(5, 5, 0), Quaternion.Identity);
            AttachLight(Facade.ObjectShell(jar), shell, "root\0"u8);
            DbAnim.ComposeFor(jar);
            Observe(owner, false);

            long mark = SceneDb.Objects.MarkAt(owner.Index);
            DesignateCharacter(owner, shell);
            KindCheck(SceneDb.Objects.MarkAt(owner.Index) > mark &&
                (SceneDb.Objects.DirtyAt(owner.Index) & Dirty.Visible) != 0, "missing character visibility update");
            Observe(owner, true);
            ObjectSlots.Detach(jar);
            if (SceneDb.ObjScene[jar.Index] != scene)
                ObjectSlots.JoinScene(jar, Facade.ObjectShell(jar), scene, world);
            PoseRoot(jar, new(5, 5, 0), Quaternion.Identity);
            Observe(default, false);
            void Reject(DbId id, nint other)
            {
                try { DesignateCharacter(id, other); throw new InvalidDataException("Accepted a foreign or retired owner."); }
                catch (InvalidOperationException ex) when (ex.Message == "Missing CX character owner.") { }
            }
            Reject(twin, shell);
            ObjectSlots.DestroyRecord(jar);
            Reject(jar, Facade.ObjectShell(twin));
            KindCheck(!ObjectSlots.Has(twin, SeamFlag.Character), "unrelated twin marked");
        }
        finally
        {
            if (SceneDb.Objects.Valid(jar)) ObjectSlots.DestroyRecord(jar);
            if (SceneDb.Objects.Valid(twin)) ObjectSlots.DestroyRecord(twin);
            if (SceneDb.Objects.Valid(owner)) ObjectSlots.DestroyRecord(owner);
        }
        present();
        KindCheck(!SceneDb.Objects.Valid(jar) && !SceneDb.Objects.Valid(twin) && !SceneDb.Objects.Valid(owner),
            "retained character control");
        for (int k = 0; k < DbInputs.LightCount; ++k)
            if (DbInputs.Light(k, out var lamp) && lamp.Obj == jar)
                throw new InvalidDataException("Retired jar still owns a light.");
        Console.WriteLine("CX character shared=isolated jar=static,dynamic,static lod=matched foreign=refused retired=clean");
    }
}
