using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Anim;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private sealed partial class Body
    {
        internal readonly Dictionary<DbId, string> AddIns = [];
    }

    internal void ForgetDirectorAddIn(uint id, DbId obj)
    {
        if (_actors.TryGetValue(id, out var body)) body.AddIns.Remove(obj);
    }

    private static bool Disclosed(Body body) => body.Posed && !body.AdmissionOpen &&
        SceneDb.Objects.Valid(body.Root) && SceneDb.ObjVisible[body.Root.Index] &&
        SceneDb.ObjTint[body.Root.Index].W > 0;

    // Bodies, equipment and runs are separate lifetimes. A network ID is
    // neither a lifetime nor something the offline editor needs to know.
    internal void CaptureDirectorActors(DirectorFrame f, IReadOnlyDictionary<uint, string>? names)
    {
        foreach (var body in _actors.Values)
        {
            if (!Disclosed(body) || SceneDb.ObjScene[body.Root.Index] != Scene) continue;
            string kind = body.IsItem ? "item" : "actor";
            string id = f.Id(kind, body.Root);
            int root = body.Root.Index;
            var matrix = SceneDb.ObjWorld[root];
            var dyes = BodyPaletteRows(body);
            // Only the client-visible creature label. The model resref remains
            // available through resource, and neither label nor resref is an ID.
            string? modelName = body.IsItem ? null : names?.GetValueOrDefault(body.ActorId);
            if (string.IsNullOrWhiteSpace(modelName) || modelName.Length > 256 || modelName.Any(char.IsControl))
            {
                modelName = null;
                if (!body.IsItem) f.Missing("character_name");
            }
            f.Put(kind, id, new {
                modelName,
                resource = f.Model(body.Root), visible = true, tint = SceneDb.ObjTint[root],
                opacity = SceneDb.ObjTint[root].W, baseScale = body.BaseScale,
                appearance = body.IsItem ? (int?)null : body.Motion.Appearance,
                animation = body.IsItem ? (int?)null : body.Motion.Animation
            }, f.Pose(matrix.Translation, DbAnim.RotOf(matrix), DbAnim.ScaleOf(matrix)));
            foreach (var (part, index) in body.Pieces.Select((part, index) => (part, index)))
            {
                int o = part.Index;
                if (!SceneDb.Objects.Valid(part) || !SceneDb.ObjVisible[o] || SceneDb.ObjTint[o].W <= 0) continue;
                string piece = f.Id("piece", part);
                int at = SceneDb.ObjAttachPart[o];
                DbId parent = SceneDb.ObjAttachTo[o];
                if (index > 0 && (uint)at < SceneDb.MaxParts && SceneDb.Parts.LiveAt(at))
                    parent = SceneDb.PartObj[at];
                var textures = new List<object>();
                int first = SceneDb.ObjPartFirst[o], end = first + SceneDb.ObjPartCount[o];
                for (int p = first; p < end; ++p)
                {
                    int recipe = SceneDb.PartRecipe[p];
                    if (recipe < 0) continue;
                    for (int layer = 0; layer < PartSlots.Slots; ++layer)
                    {
                        var tex = SceneDb.PartTex(p, recipe, layer);
                        if (tex.IsNull) continue;
                        bool plt = TexRegistry.KindOf(tex) == TexKind.Plt;
                        var handle = f.Resource(TexRegistry.ResrefOf(tex), plt ? 6 : 0);
                        if (handle != null) textures.Add(new { node = SceneDb.NodeNameOf(p), layer, resource = handle, plt });
                    }
                }
                f.Put("piece", piece, new {
                    owner = id, index, resource = f.Model(part),
                    parent = index > 0 && body.Pieces.Contains(parent) ? f.Id("piece", parent) : null,
                    socket = index == 0 || at < 0 ? null : SceneDb.NodeNameOf(at),
                    graft = DbAnim.Grafted(o), mode = SceneDb.ObjAttachMode[o], tint = SceneDb.ObjTint[o],
                    scale = SceneDb.ObjScale[o], textures, dyeRows = dyes[index],
                    addIn = f.Resource(body.AddIns.GetValueOrDefault(part))
                });
                CaptureDirectorRuns(f, part, id, piece);
            }
            if (!body.IsItem)
            {
                f.Missing("corpse_and_death_reason");
                f.Missing("look_at_targets");
            }
        }
    }

    private static void CaptureDirectorRuns(DirectorFrame f, DbId obj, string owner, string? piece = null)
    {
        var occurrences = new Dictionary<string, int>(StringComparer.Ordinal);
        int count = DbAnim.RunCount(obj);
        for (int layer = 0; layer < count; layer++)
        {
            var run = new RunRef(DbAnim.RunSlot(obj, layer));
            if (run.IsNull || run.Clip is not { } clip) { f.Missing("animation_clip"); continue; }
            int ordinal = occurrences.GetValueOrDefault(clip.Name);
            occurrences[clip.Name] = ordinal + 1;
            if (ordinal != 0) f.Missing("duplicate_run_identity");
            string id = f.Id("run", $"{obj.Value}/{clip.Name}/{ordinal}");
            f.Put("run", id, new {
                owner, piece, layer, clip = clip.Name, flags = run.Flags, rate = run.Rate,
                phase_us = (long)Math.Round(run.Time * 1e6), length_us = (long)Math.Round(clip.Length * 1e6),
                blend = run.Blend, blend_us = (long)Math.Round(run.BlendTime * 1e6),
                loop = (run.Flags & RunFlags.Loop) != 0
            });
        }
    }
}
