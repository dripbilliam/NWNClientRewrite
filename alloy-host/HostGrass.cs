using System.Numerics;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Engine;
using CX.Framework;

namespace CX.Alloy
{
    internal static unsafe partial class GrassField
    {
        // Original material records for the active world. Only CX enrolls
        // walkmesh parts and resolves grass textures during its passes.
        private static DbId _hostScene;
        private static readonly byte[] Records = GC.AllocateArray<byte>(
            MaxGrassMaterials * EngineLayout.GrassInfoStride, pinned: true);
        private static readonly float[] Distances = GC.AllocateArray<float>(2, pinned: true);
        private static readonly byte[] Enabled = GC.AllocateArray<byte>(1, pinned: true);
        private static int _hostMaterials, _hostDraws;

        internal static void HostBegin(DbId scene)
        {
            if (!_hostScene.IsNull || _standalone != null ||
                !SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index])
                throw new InvalidOperationException("Alloy grass requires a single live world.");
            _hostScene = scene;
            // Supply the stock game's base distances when CX's range is Auto.
            // Never replace the user's grass preset on entry or travel.
            Distances[0] = 900f;
            Distances[1] = 225f;
            Enabled[0] = 1;
        }

        private static CAurGrassInfo HostRecord(int index)
        {
            fixed (byte* p = Records) return new CAurGrassInfo((nint)p)[index];
        }

        // Explicit fixtures only. The live area supplies materials, never a preset.
        internal static void HostOptions(int mode, float farSquared, float nearSquared, float densityScale, float wind, bool parting)
        {
            if (_hostScene.IsNull || mode is < 0 or > 2 || !float.IsFinite(farSquared) ||
                !float.IsFinite(nearSquared) || farSquared <= nearSquared || nearSquared < 0 ||
                !float.IsFinite(densityScale) || densityScale is < 0 or > 4 ||
                !float.IsFinite(wind) || wind is < 0 or > 4)
                throw new InvalidDataException("Invalid NWN grass options.");
            if (Enabled[0] != mode || Grass.Density.V != Grass.Density.Default * densityScale)
                CasterPass.ShadowObservation.ClearGrassReceipt();
            Distances[0] = farSquared;
            Distances[1] = nearSquared;
            // Preserve CX's quality preset at the client's default multiplier.
            // Fast explicitly selects CX's atlas cards. Full uses its blades.
            // CX's settings own the range and rebake notification.
            Grass.Density.Set(Grass.Density.Default * densityScale);
            Grass.Style.Set(mode == 1 ? Grass.StyleTextures : Grass.StyleBlades);
            Grass.Wind.Set(wind);
            Grass.Push.Set(parting ? Grass.Push.Default : 0f);
            Enabled[0] = (byte)mode;
        }

        internal static void HostMaterial(int index, string name, float density, float height,
            Vector3 ambient, Vector3 diffuse, Vector4 weights)
        {
            if (_hostScene.IsNull || _standalone != null || (uint)index >= MaxGrassMaterials ||
                string.IsNullOrWhiteSpace(name) || name.Length > 31 || name.Any(c => c is < ' ' or > '~') ||
                !float.IsFinite(density) || density < 0 || !float.IsFinite(height) || height < 0 ||
                !float.IsFinite(ambient.LengthSquared()) || !float.IsFinite(diffuse.LengthSquared()) ||
                !float.IsFinite(weights.LengthSquared()) || Vector4.Min(weights, Vector4.Zero) != Vector4.Zero)
                throw new InvalidDataException($"Invalid grass material {index} ({name}).");
            var info = HostRecord(index);
            if (info.InUse != 0) throw new InvalidDataException($"Duplicate grass material {index}.");
            WriteGrass(info, name, density, height, ambient, diffuse, weights);
            ++_hostMaterials;
        }

        private static void WriteGrass(CAurGrassInfo info, string name, float density, float height,
            Vector3 ambient, Vector3 diffuse, Vector4 weights)
        {
            Span<byte> field = new((void*)(info.Ptr + EngineLayout.GrassInfoName), 32);
            field.Clear();
            Encoding.ASCII.GetBytes(name, field);
            info.Density = density;
            info.Height = height;
            info.Ambient = ambient;
            info.Diffuse = diffuse;
            weights.CopyTo(info.Prob);
            info.InUse = 1;
        }

        internal static void CheckHostRecords(DbId scene)
        {
            HostBegin(scene);
            try
            {
                HostOptions(1, 900f, 225f, 1f, 1f, false);
                if (Grass.Style.V != Grass.StyleTextures || Grass.Push.V != 0f || Distances[0] != 900f)
                    throw new InvalidOperationException("Invalid fast grass settings.");
                HostOptions(1, 900f, 225f, .5f, 1f, false);
                if (Grass.Density.V != Grass.Density.Default * .5f)
                    throw new InvalidOperationException("Missing grass density change.");
                HostOptions(0, 900f, 225f, 0f, 0f, false);
                if (Enabled[0] != 0 || Grass.Density.V != 0 || Grass.Wind.V != 0)
                    throw new InvalidOperationException("Disabled grass retained its settings.");
                HostOptions(2, 1600f, 225f, 1f, 1f, true);
                if (Grass.Style.V != Grass.StyleBlades || Grass.Push.V <= 0 || Grass.Density.V != Grass.Density.Default)
                    throw new InvalidOperationException("Full grass did not recover its preset.");
                var ambient = new Vector3(.5f, .6f, .3f);
                var diffuse = new Vector3(.3f, .4f, .8f);
                Vector4 weights = new(.1f, .2f, .3f, .4f);
                HostMaterial(17, "grass", 5f, 1.2f, ambient, diffuse, weights);
                var record = HostRecord(17);
                if (HostRecord(16).InUse != 0 || HostRecord(18).InUse != 0 || record.InUse == 0 ||
                    record.Density != 5f || record.Height != 1.2f || record.Ambient != ambient ||
                    record.Diffuse != diffuse || new Vector4(record.Prob) != weights ||
                    Marshal.PtrToStringAnsi(record.Ptr + EngineLayout.GrassInfoName) != "grass")
                    throw new InvalidOperationException("Sparse grass record changed field order.");
            }
            finally { HostEnd(scene); }
            if (HostRecord(17).InUse != 0 || !_grassInfo.IsNull || !_binBucket.IsNull || VkOn || VkLast(out _).Patches != 0)
                throw new InvalidOperationException("Grass area still armed after retirement.");
        }

        internal static void HostSeal(DbId scene)
        {
            if (_hostScene != scene || Distances[0] <= 0)
                throw new InvalidOperationException("Invalid area or missing grass settings.");
            // Replacing a tile can complete the same grid again. Its materials still belong to this scene.
            if (_standalone?.Scene == scene) return;
            fixed (byte* enabled = Enabled)
            fixed (float* distances = Distances)
                AttachStandalone(AlloyRenderer._log ?? throw new InvalidOperationException("Missing world renderer."),
                    scene, HostRecord(0), MaxGrassMaterials, enabled, distances, distances + 1);
        }

        // Count a world frame only after CX actually recorded the indirect
        // draws for this pass. A previous frame's shadow data is insufficient.
        internal static void HostRecorded()
        {
            if (_hostMaterials == 0 || Enabled[0] == 0 || !Grass.Enabled.V || Grass.Density.V <= 0) return;
            if (!VkOn) throw new InvalidOperationException("Requested Alloy grass pass is unavailable.");
            if (_prepGen != AlloyRenderer.PassGen)
                throw new InvalidOperationException("Alloy skipped grass staging for the current world.");
            if (VkLast(out _).Patches > 0) ++_hostDraws;
        }

        internal static void HostEnd(DbId scene)
        {
            if (_hostScene.IsNull) return;
            if (scene != _hostScene) throw new InvalidOperationException("Wrong grass scene retired.");
            DetachStandalone(scene);
            Array.Clear(Records);
            Array.Clear(Distances);
            Array.Clear(Enabled);
            _hostMaterials = _hostDraws = 0;
            _hostScene = default;
        }

        internal static object HostStats()
        {
            VkFrame f = VkLast(out bool ground);
            int ready = 0, classified = 0, kinds = 0;
            for (int i = 0; i < MaxGrassMaterials; ++i)
            {
                if (!_vkg.Live[i] || _vkg.Tids[i] == 0) continue;
                ++ready;
                if (_cls[i].Done && _cls[i].Tid == _vkg.Tids[i])
                {
                    ++classified;
                    kinds |= _cls[i].Kinds;
                }
            }
            return new
            {
                active = VkOn && Grass.Density.V > 0, materials = _hostMaterials, ready, classified, kinds,
                held = _standalone?.Atlases.Count(TexRegistry.Valid) ?? 0, pending = _gr.M >= 0,
                mode = Enabled[0] == 0 || !Grass.Enabled.V ? 0 : Grass.Style.V == Grass.StyleTextures ? 1 : 2,
                scale = Grass.Density.V / Grass.Density.Default,
                wind = Grass.Wind.V, parting = Grass.Push.V > 0, drawn = _hostDraws,
                enrolled = _dbListN,
                faces = _faceCount, resident = _bladesResident, patches = f.Patches, ground = f.Patches > 0 && ground,
                cards = f.Slots, near = f.BladeNear, far = f.BladeFar, frames = _frames,
                procedural = Grass.Style.V == Grass.StyleBlades, gain = Grass.Density.V,
                casters = CastsInto(0), pushers = _pushers, cullers = _cullers,
                cascadeMask = CasterPass.ShadowObservation.GrassMask, castLive = AlloyRenderer.HostGrassCastLive,
                sampledMask = CasterPass.ShadowObservation.GrassSampled, reuseFrames = CasterPass.ShadowObservation.GrassReuseFrames,
                refused = _refused, overflow = _dbOverflow + _slotsOver + _clipped,
                thinned = _thinned, capped = _capped || _patchCapped || _thinned > 0
            };
        }
    }
}

namespace NWNAnalog.AlloyHost
{
    public static unsafe partial class LiveClient
    {
        [UnmanagedCallersOnly]
        public static int GrassOptions(int generation, int mode, double farSquared, double nearSquared, double densityScale, double wind, int parting)
        {
            try
            {
                RequireOwner();
                if (_area == null || _area.Generation != generation)
                    throw new InvalidOperationException("Stale grass option generation.");
                GrassField.HostOptions(mode, (float)farSquared, (float)nearSquared, (float)densityScale, (float)wind, Flag(parting));
                return 0;
            }
            catch (Exception error) { return Fail(error); }
        }

        [UnmanagedCallersOnly]
        public static int GrassMaterial(int generation, int index, byte* texture, double density, double height,
            double ar, double ag, double ab, double dr, double dg, double db, double q0, double q1, double q2, double q3)
        {
            try
            {
                RequireOwner();
                if (_area == null || _area.Generation != generation || _area.Count != 0)
                    throw new InvalidOperationException("Grass requires the current area before its tiles.");
                string name = Text(texture);
                GrassField.HostMaterial(index, name, (float)density, (float)height,
                    new((float)ar, (float)ag, (float)ab), new((float)dr, (float)dg, (float)db),
                    new((float)q0, (float)q1, (float)q2, (float)q3));
                return 0;
            }
            catch (Exception error) { return Fail(error); }
        }
    }
}
