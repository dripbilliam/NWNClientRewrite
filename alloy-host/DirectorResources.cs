using System.Runtime.InteropServices;
using System.Security.Cryptography;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

// The native catalog can fork immutable bindings while its owner still exists.
// The worker hashes the borrowed bytes before returning. No CX textures,
// resource buffers or private source paths are handed to the file writer.
namespace CX.Alloy.Db
{
    internal sealed unsafe partial class SessionCatalog
    {
        internal long DirectorStamp(string name, ushort type) => Locate(name, type);

        [UnmanagedCallersOnly]
        private static void DirectorHash(nint context, byte* data, int count, byte* error)
        {
            var handle = GCHandle.FromIntPtr(context);
            var result = (TaskCompletionSource<string?>)handle.Target!;
            try
            {
                result.TrySetResult(error != null || data == null || count <= 0 ? null :
                    Convert.ToHexStringLower(SHA256.HashData(new ReadOnlySpan<byte>(data, count))));
            }
            catch { result.TrySetResult(null); }
            finally { handle.Free(); }
        }

        internal Task<string?> DirectorDigest(string name, ushort type, long stamp)
        {
            Span<byte> key = stackalloc byte[256];
            Name(name, key);
            var result = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
            var handle = GCHandle.Alloc(result);
            fixed (byte* p = key)
            {
                long actual = _locate(p, type, GCHandle.ToIntPtr(handle), &DirectorHash);
                if (actual <= 0) handle.Free();
                if (actual != stamp || actual <= 0) return Task.FromResult<string?>(null);
            }
            return result.Task;
        }
    }
}

namespace NWNAnalog.AlloyHost
{
    internal sealed record DirectorResource(string Id, string Resref, int Type, int Storage, Task<string?> Digest)
    {
        internal readonly HashSet<string> Dependencies = new(StringComparer.Ordinal);
    }

    internal sealed partial class DirectorFrame
    {
        private readonly Dictionary<(string Name, int Type, long Stamp), DirectorResource> _resources = [];
        private readonly Dictionary<string, DirectorResource> _byId = [];
        private readonly Dictionary<(string, int), string?> _frameResources = [];
        private readonly Dictionary<DbId, string?> _frameModels = [];

        internal string? Resource(string? resref, int type = 2002)
        {
            if (string.IsNullOrWhiteSpace(resref) || resref.Equals("null", StringComparison.OrdinalIgnoreCase) || resref == "****")
                return null;
            string name = resref.Trim().ToLowerInvariant();
            if (name.Length > 64 || name.Any(c => char.IsControl(c) || c is '/' or '\\' or ':') || name.Contains(".."))
            {
                Missing("invalid_resref");
                return null;
            }
            if (_frameResources.TryGetValue((name, type), out var known)) return known;
            ushort actual = type == 0 ? TexLoad.CatalogRaster(_catalog, name) : checked((ushort)type);
            long stamp = actual == 0 ? 0 : _catalog.DirectorStamp(name, actual);
            if (!_resources.TryGetValue((name, actual, stamp), out var entry))
            {
                if (_resources.Count >= 8192) throw new InvalidDataException("Capture resource budget reached.");
                string id = "resource-" + (_resources.Count + 1);
                entry = new(id, name, actual, stamp > 0 ? _catalog.StorageKind(name, actual) : 0,
                    stamp > 0 ? _catalog.DirectorDigest(name, actual, stamp) : Task.FromResult<string?>(null));
                _byId.Add(id, entry);
                _resources.Add((name, actual, stamp), entry);
            }
            return _frameResources[(name, type)] = entry.Id;
        }

        // A SET can designate a replacement for every cell. Only a model
        // containing the matching slot actually acquired that texture.
        internal object? TileReplacement(DbId obj, string requested)
        {
            if (string.IsNullOrWhiteSpace(requested) || requested == "****") return null;
            if (requested.Length > 64 || requested.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('_' or '-')))
            {
                Missing("tile_replacement_name");
                return null;
            }
            string? model = Model(obj);
            string? texture = model == null ? null : _byId[model].Dependencies.FirstOrDefault(id =>
                _byId[id].Type != 2002 && requested.Equals(_byId[id].Resref, StringComparison.OrdinalIgnoreCase));
            return new { requested, resource = texture };
        }

        internal string? Model(DbId obj)
        {
            if (!SceneDb.Objects.Valid(obj)) return null;
            if (_frameModels.TryGetValue(obj, out var cached)) return cached;
            int i = obj.Index;
            var model = SceneDb.ObjModel[i];
            string? name = SceneDb.ObjSeamModelName[i];
            string? id = Resource(string.IsNullOrEmpty(name) ? model?.Name : name);
            _frameModels.Add(obj, id);
            if (id == null) return null;
            var links = _byId[id].Dependencies;
            void Link(string? child) { if (child != null && child != id) links.Add(child); }
            for (var parent = model?.Super; parent != null; parent = parent.Super)
                Link(Resource(parent.Name));
            int first = SceneDb.ObjPartFirst[i], end = first + SceneDb.ObjPartCount[i];
            for (int p = first; p < end; ++p)
            {
                if (SceneDb.PartKindOf[p] == PartKind.Reference) Link(Model(SceneDb.PartRefObj[p]));
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0) continue;
                for (int slot = 0; slot < PartSlots.Slots; ++slot)
                {
                    var tex = SceneDb.PartTex(p, recipe, slot);
                    if (tex.Value == 0) continue;
                    string bitmap = TexRegistry.ResrefOf(tex);
                    if (string.IsNullOrEmpty(bitmap)) continue;
                    Link(Resource(bitmap, TexRegistry.KindOf(tex) == TexKind.Plt ? 6 : 0));
                }
            }
            return id;
        }
    }
}
