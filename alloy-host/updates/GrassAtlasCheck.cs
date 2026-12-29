using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace CX.Alloy.Db
{
    internal static unsafe partial class TexRegistry
    {
        internal static int GrassCheckReferences(TexId id)
        {
            lock (_lock) return Valid(id) ? cxrs_tex_slot_refs(_tbl, id.Index) : 0;
        }
    }
}

namespace CX.Alloy
{
    internal static unsafe partial class GrassField
    {
        private static void CheckGrassOwner(DbId scene)
        {
            try { CheckStandaloneAtlases(scene); }
            catch (InvalidOperationException e) when (e.Message == "Wrong standalone grass scene.") { return; }
            throw new InvalidDataException("Accepted a different or retired grass scene.");
        }

        // Use the production material writer on a real world with the installed atlas.
        // Slot 3 is the standard grass surface. Slot 17 tests a sparse shared reference.
        internal static void CheckGrassAdmission(DbId scene)
        {
            void Write(int slot, string name)
                => HostMaterial(slot, name, 5f, 1.2f, new(.5f, .6f, .3f), new(.3f, .4f, .8f), new Vector4(.25f));
            RequireNoGrassResult();
            Console.WriteLine($"CX grass startup off={_off} gameBins={!_binBucket.IsNull} records={!_grassInfo.IsNull} " +
                $"reader={TexRegistry.CatalogReader != null} world={SceneDb.SceneIsWorld[scene.Index]}");
            CheckGrassOwner(scene);
            HostBegin(scene);
            Write(3, "grass");
            Write(17, "grass");
            HostSeal(scene);
            TexId shared = _standalone!.Atlases[3];
            HostSeal(scene);
            if (!TexRegistry.Valid(shared) || !_standalone.Atlases[17].Equals(shared) ||
                !_standalone.Atlases[4].IsNull || TexRegistry.GrassCheckReferences(shared) != 2)
                throw new InvalidDataException("Sparse grass material references did not match.");
            CheckGrassOwner(default);
            try { HostBegin(scene); throw new InvalidDataException("Accepted another grass owner."); }
            catch (InvalidOperationException e) when (e.Message == "Alloy grass requires a single live world.") { }
            try { HostEnd(default); throw new InvalidDataException("Retired the wrong scene."); }
            catch (InvalidOperationException e) when (e.Message == "Wrong grass scene retired.") { }
            CheckStandaloneAtlases(scene);
            HostEnd(scene);
            if (TexRegistry.GrassCheckReferences(shared) != 0 || HostRecord(17).InUse != 0)
                throw new InvalidDataException("Early departure retained the grass materials.");
            CheckGrassOwner(scene);
            NWNAnalog.Upgrade.WorldSessionCheck.WaitForCatalog();

            HostBegin(scene);
            Write(3, "cx_grass_absent");
            HostSeal(scene);
            NWNAnalog.Upgrade.WorldSessionCheck.WaitForCatalog();
            try { CheckStandaloneAtlases(scene); throw new InvalidDataException("Accepted the absent atlas."); }
            catch (InvalidOperationException e) when (e.Message == "Unavailable grass atlas cx_grass_absent.") { }
            HostEnd(scene);
            HostBegin(scene);
            Write(3, "grass");
            HostSeal(scene);
            NWNAnalog.Upgrade.WorldSessionCheck.WaitForCatalog();
            CheckStandaloneAtlases(scene);
            TexId id = _standalone!.Atlases[3];
            if (_cls[3].Done || _grassInfo.IsNull || _grassInfo.Count != MaxGrassMaterials || GrassInfo(3).Ptr != HostRecord(3).Ptr ||
                !AnyGrassMaterialInUse() || GrassInfo(3).InUse == 0 || GrassInfo(17).InUse != 0 ||
                TexRegistry.GrassCheckReferences(id) != 1 || TexRegistry.ResrefOf(id) != "grass")
                throw new InvalidDataException($"Wrong grass input. Atlas {TexRegistry.ResrefOf(id)} references={TexRegistry.GrassCheckReferences(id)}.");
            Console.WriteLine($"CX grass records active={VkOn} ready={TexRegistry.Resident(id)} sparse=true early=true missing=true");
        }

        internal static void CheckGrassResident(DbId scene)
        {
            CheckStandaloneAtlases(scene);
            TexId id = _standalone!.Atlases[3];
            bool full = TexRegistry.TryResident(id, out uint tid, out var handle);
            Console.WriteLine($"CX grass atlas resident={tid} full={full} handle={handle != 0} active={VkOn} " +
                $"name={TexRegistry.ResrefOf(id)} references={TexRegistry.GrassCheckReferences(id)}");
            if (!full || tid == 0 || handle == 0 || TexRegistry.GrassCheckReferences(id) != 1)
                throw new InvalidDataException("The installed grass atlas was not resident after presentation.");
            int* tids = stackalloc int[MaxGrassMaterials];
            bool* live = stackalloc bool[MaxGrassMaterials];
            ResolveTextures(tids, live);
            if (!live[3] || tids[3] != tid || live[17] || tids[17] != 0)
                throw new InvalidDataException("Grass sampler did not use the active scene atlas.");
            Console.WriteLine($"CX grass sampler slot3={tids[3]} inactive17={tids[17]}");
            HostRecorded();
            VkFrame frame = VkLast(out bool ground);
            bool matched = false;
            for (int k = 0; k < frame.Slots; ++k)
                if (VkSlot(k, out _, out _) == tid) matched = true;
            bool blades = Grass.Style.V == Grass.StyleBlades;
            bool classified = _cls[3].Done && _cls[3].Tid == tid;
            Console.WriteLine($"CX grass submission blades={blades} card={matched} classified={classified} " +
                $"kinds={_cls[3].Kinds} near={frame.BladeNear} far={frame.BladeFar} patches={frame.Patches} " +
                $"faces={_faceCount} ground={ground} atlas={_vkg.Tids[3]}");
            if (WalkmeshRegistrations == 0 || WalkmeshRegistrations > _dbListN || _faceCount == 0 || _hostDraws == 0 || frame.Patches == 0 ||
                !_vkg.Live[3] || _vkg.Tids[3] != tid || _refused != 0 || _dbOverflow != 0)
                throw new InvalidDataException("Missing CX grass submission for the installed surface.");
            if (blades ? !classified || _cls[3].Kinds == 0 || frame.BladeNear + frame.BladeFar == 0 : !matched)
                throw new InvalidDataException("Missing the requested CX grass style.");
        }

        internal static void RequireGrassRead(DbId scene)
        {
            CheckStandaloneAtlases(scene);
            TexId id = _standalone!.Atlases[3];
            if (_gr.M != 3 || _gr.Pending || _gr.Buf.IsNull || _gr.Cl == null || _cls[3].Done ||
                !TexRegistry.TryResident(id, out uint tid, out _) || tid != _gr.Tid)
                throw new InvalidDataException($"Expected a submitted grass read at departure. material={_gr.M} " +
                    $"pending={_gr.Pending} classified={_cls[3].Done} buffer={!_gr.Buf.IsNull}.");
            Console.WriteLine($"CX grass departing with submitted read material={_gr.M} atlas={tid} generation={_gr.Gen}");
        }

        internal static void RequireNoGrassResult()
        {
            if (_cls[3].Done || _gr.M >= 0 || _standalone != null || _dbListN != 0 || WalkmeshRegistrations != 0 || _faceCount != 0 ||
                _bladesResident != 0 || VkLast(out _).Patches != 0)
                throw new InvalidDataException("A departed scene left grass data or a completed read.");
        }

        internal static void CheckGrassDeparture(DbId scene)
        {
            TexId id = _standalone?.Atlases[3] ?? default;
            int oldGeneration = _gr.Gen;
            bool pending = _gr.M >= 0;
            HostEnd(scene);
            if (pending && oldGeneration == _gr.Gen)
                throw new InvalidDataException("The departing grass callback still owns the readback buffer.");
            if (_standalone != null || _gr.M >= 0 || _gr.Pending || !_gr.Buf.IsNull || _gr.Cl != null ||
                VkOn || !_grassInfo.IsNull || _grassEnabled != null || _farDist != null || _nearRadius != null ||
                TexRegistry.GrassCheckReferences(id) != 0 || HostRecord(3).InUse != 0)
                throw new InvalidDataException("Grass retained a scene input.");
            CheckGrassOwner(scene);
        }
    }
}
