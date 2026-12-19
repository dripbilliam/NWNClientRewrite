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
        // Each world owns the same CAurGrassInfo array the DB baker and
        // shaders read. The active bins are the DB's enrolled AABB parts.
        private static DbId _hostScene;
        private static readonly nint[] Heads = GC.AllocateArray<nint>(4, pinned: true);
        private static readonly byte[] Records = GC.AllocateArray<byte>(
            MaxGrassMaterials * EngineLayout.GrassInfoStride, pinned: true);
        private static readonly float[] Distances = GC.AllocateArray<float>(2, pinned: true);
        private static readonly byte[] Enabled = GC.AllocateArray<byte>(1, pinned: true);
        private static readonly TexId[] Atlases = new TexId[MaxGrassMaterials];
        private static GCHandle _hostBins;
        private static int _hostMaterials, _hostDraws;
        private static float _densityScale;

        internal static void HostBegin(DbId scene, ExtenderLog log)
        {
            if (!_hostScene.IsNull || !_binBucket.IsNull || !_grassInfo.IsNull ||
                !SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index])
                throw new InvalidOperationException("Alloy grass requires a single live world.");
            _hostScene = scene;
            _log = log;
            fixed (nint* p = Heads) _grassInfo = new EngineList((nint)p);
            fixed (byte* p = Records) _grassInfo.Items = (nint)p;
            fixed (byte* p = Enabled) _grassEnabled = p;
            fixed (float* p = Distances) { _farDist = p; _nearRadius = p + 1; }
            ResetBake();
            ResetPeriod();
        }

        // Apply edits at the host frame boundary. A deferred Forget during
        // StageVk would invalidate the marker for the pass already in progress.
        private static void ResetBake()
        {
            _rebake = false;
            _prepGen = -1;
            _mask.Patches = -1;
            _thinned = 0;
            _vkg.PushWasN = _pushCull.WasN = -1;
            _pushers = _cullers = 0;
            VkDrew(default, false);
            Forget();
        }

        internal static void HostOptions(int mode, float farSquared, float nearSquared, float densityScale, float wind, bool parting)
        {
            if (_hostScene.IsNull || mode is < 0 or > 2 || !float.IsFinite(farSquared) ||
                !float.IsFinite(nearSquared) || farSquared <= nearSquared || nearSquared < 0 ||
                !float.IsFinite(densityScale) || densityScale is < 0 or > 4 ||
                !float.IsFinite(wind) || wind is < 0 or > 4)
                throw new InvalidDataException("Invalid NWN grass options.");
            if (*_grassEnabled != mode || _densityScale != densityScale)
                CasterPass.ShadowObservation.ClearGrassReceipt();
            *_farDist = farSquared;
            *_nearRadius = nearSquared;
            // Preserve CX's quality preset at the client's default multiplier.
            // Fast explicitly selects CX's atlas cards. Full uses its blades.
            _densityScale = densityScale;
            float gain = Math.Min(Grass.Density.Max, Grass.Density.Default * densityScale);
            int style = mode == 1 ? Grass.StyleTextures : Grass.StyleBlades;
            if (Grass.Density.V != gain || Grass.Style.V != style)
            {
                Grass.Density.V = gain;
                Grass.Style.V = style;
                ResetBake();
            }
            Grass.Wind.V = wind;
            Grass.Push.V = parting ? Grass.Push.Default : 0f;
            *_grassEnabled = (byte)mode;
            if (mode == 0 || gain == 0) VkDrew(default, false);
        }

        internal static void HostMaterial(int index, string name, float density, float height,
            Vector3 ambient, Vector3 diffuse, Vector4 weights)
        {
            if (_hostScene.IsNull || !_binBucket.IsNull || (uint)index >= MaxGrassMaterials ||
                string.IsNullOrWhiteSpace(name) || name.Length > 31 || name.Any(c => c is < ' ' or > '~') ||
                !float.IsFinite(density) || density < 0 || !float.IsFinite(height) || height < 0 ||
                !float.IsFinite(ambient.LengthSquared()) || !float.IsFinite(diffuse.LengthSquared()) ||
                !float.IsFinite(weights.LengthSquared()) || Vector4.Min(weights, Vector4.Zero) != Vector4.Zero)
                throw new InvalidDataException($"Invalid grass material {index} ({name}).");
            _grassInfo.Count = Math.Max(_grassInfo.Count, index + 1);
            var info = GrassInfo(index);
            if (info.InUse != 0) throw new InvalidDataException($"Duplicate grass material {index}.");
            TexId atlas = TexRegistry.Acquire(name, TexKind.Plain, cuts: true);
            try
            {
                TexRegistry.ExpectKind(atlas, TexKind.Plain);
                WriteGrass(info, name, density, height, ambient, diffuse, weights);
                Atlases[index] = atlas;
            }
            catch
            {
                TexRegistry.Release(atlas);
                throw;
            }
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
            HostBegin(scene, new ExtenderLog());
            try
            {
                HostOptions(1, 900f, 225f, 1f, 1f, false);
                if (Grass.Style.V != Grass.StyleTextures || Grass.Push.V != 0f || *_farDist != 900f)
                    throw new InvalidOperationException("Invalid fast grass settings.");
                _grassInfo.Count = 18;
                var ambient = new Vector3(.5f, .6f, .3f);
                var diffuse = new Vector3(.3f, .4f, .8f);
                Vector4 weights = new(.1f, .2f, .3f, .4f);
                WriteGrass(GrassInfo(17), "grass", 5f, 1.2f, ambient, diffuse, weights);
                var record = GrassInfo(17);
                if (MaterialInUse(3) || MaterialInUse(16) || MaterialInUse(18) || !MaterialInUse(17) ||
                    record.Density != 5f || record.Height != 1.2f || record.Ambient != ambient ||
                    record.Diffuse != diffuse || new Vector4(record.Prob) != weights ||
                    Marshal.PtrToStringAnsi(record.Ptr + EngineLayout.GrassInfoName) != "grass")
                    throw new InvalidOperationException("Sparse grass record changed field order.");
                _mask.Patches = 8;
                _thinned = 1;
                _prepGen = 10;
                HostOptions(1, 900f, 225f, .5f, 1f, false);
                if (_rebake || _mask.Patches != -1 || _thinned != 0 || _prepGen != -1 || Grass.Density.V != Grass.Density.Default * .5f)
                    throw new InvalidOperationException("Stale grass bake after density change.");
                HostOptions(0, 900f, 225f, 0f, 0f, false);
                if (*_grassEnabled != 0 || Grass.Density.V != 0 || Grass.Wind.V != 0)
                    throw new InvalidOperationException("Disabled grass retained its settings.");
                HostOptions(2, 1600f, 225f, 1f, 1f, true);
                if (Grass.Style.V != Grass.StyleBlades || Grass.Push.V <= 0 || Grass.Density.V != Grass.Density.Default)
                    throw new InvalidOperationException("Full grass did not recover its preset.");
            }
            finally { HostEnd(scene); }
            if (!_grassInfo.IsNull || !_binBucket.IsNull || VkOn || VkLast(out _).Patches != 0)
                throw new InvalidOperationException("Grass area still armed after retirement.");
        }

        internal static void HostSeal(DbId scene)
        {
            if (_hostScene != scene || _hostBins.IsAllocated || *_farDist <= 0)
                throw new InvalidOperationException("Invalid area or missing grass settings.");
            if (_hostMaterials == 0) return;
            _dbScene = scene.Value;
            EnrolDb(scene);
            if (_dbOverflow != 0) throw new InvalidDataException("Alloy grass part limit exceeded.");
            _hostBins = GCHandle.Alloc(_dbList, GCHandleType.Pinned);
            fixed (nint* p = Heads) _binBucket = new EngineList((nint)(p + 2));
            _binBucket.Items = _hostBins.AddrOfPinnedObject();
            _binBucket.Count = _dbListN;
            _log?.Info($"NWN grass: {_hostMaterials} materials on {_dbListN} walkmesh parts. {Describe()}");
        }

        // NWNAnalog's texture provider for GrassField.Plan. No borrowed
        // CAurTexture pointers exist in this process. Resolve the current
        // registered Vulkan image and let CX read and classify its level 0.
        private static void ResolveTextures(int* tids, bool* live)
        {
            if (_hostScene.IsNull || _hostScene != AlloyRenderer._dbPassScene)
                throw new InvalidOperationException("Wrong scene for grass sampler lookup.");
            _binBucket.Count = _dbListN;
            for (int m = 0; m < MaxGrassMaterials; m++)
            {
                tids[m] = 0;
                if (!(live[m] = MaterialInUse(m))) continue;
                if (!TexRegistry.TryResident(Atlases[m], out uint image, out ulong handle) ||
                    handle == 0 || !VkTextures.Resident(image))
                    throw new InvalidOperationException($"Grass atlas {m} left the live registry.");
                int tid = tids[m] = checked((int)image);
                if (Grass.Style.V != Grass.StyleBlades) continue;
                var info = GrassInfo(m);
                uint hash = 2166136261u;
                byte* name = (byte*)info.Ptr + EngineLayout.GrassInfoName;
                for (int i = 0; i < 32 && name[i] != 0; ++i) hash = (hash ^ name[i]) * 16777619u;
                ref Cls c = ref _cls[m];
                if ((c.Done && c.Tid == tid && c.Name == hash) || _gr.M >= 0) continue;
                if (!VkRead(m, tid, hash, out string? why))
                    throw new InvalidOperationException($"Grass atlas {m} read failed. {why}");
                if (_gr.M < 0 && !(c.Done && c.Tid == tid && c.Name == hash))
                    throw new InvalidOperationException("Grass atlas submitted without a completion.");
            }
        }

        // Count a world frame only after CX actually recorded the indirect
        // draws for this pass. A previous frame's shadow data is insufficient.
        internal static void HostRecorded()
        {
            if (_hostMaterials == 0 || _grassEnabled == null || *_grassEnabled == 0 || Grass.Density.V <= 0) return;
            if (!VkOn) throw new InvalidOperationException("Requested Alloy grass pass is unavailable.");
            if (_drawnGen != AlloyRenderer.PassGen)
                throw new InvalidOperationException("Alloy skipped grass staging for the current world.");
            if (VkLast(out _).Patches > 0) ++_hostDraws;
        }

        internal static void HostEnd(DbId scene)
        {
            if (_hostScene.IsNull) return;
            if (scene != _hostScene) throw new InvalidOperationException("Wrong grass scene retired.");
            _binBucket = _grassInfo = default;
            _grassEnabled = null;
            _farDist = _nearRadius = null;
            if (_hostBins.IsAllocated) _hostBins.Free();
            // Ignore a late atlas completion from this area.
            _gr.Gen++;
            _gr.M = -1;
            ResetBake();
            Array.Clear(_vkg.Tids);
            Array.Clear(_vkg.Live);
            Array.Clear(Heads);
            Array.Clear(Records);
            foreach (TexId atlas in Atlases)
                if (!atlas.IsNull) TexRegistry.Release(atlas);
            Array.Clear(Atlases);
            Array.Clear(Distances);
            Array.Clear(Enabled);
            ResetPeriod();
            _hostMaterials = _hostDraws = 0;
            _densityScale = 0;
            _hostScene = default;
            _log = null;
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
                mode = _grassEnabled == null ? 0 : (int)*_grassEnabled, scale = _densityScale,
                wind = Grass.Wind.V, parting = Grass.Push.V > 0, drawn = _hostDraws,
                enrolled = _binBucket.IsNull ? 0 : _binBucket.Count,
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
