using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Read the composed scene at presentation. In particular do not ask CX to
    // recompose, resample curves, advance an animation, or drain donefade.
    internal void CaptureDirectorEffects(DirectorFrame f)
    {
        if (_effectModels.Count == 0 && _viewLights.Count == 0) return;
        var queue = new Queue<(DbId Object, bool Projectile, int? LightProgram, DbId Source, int SourcePart)>();
        var included = new HashSet<DbId>();
        var bodies = new Dictionary<DbId, Body>();

        bool Presented(DbId obj) => SceneDb.Objects.Valid(obj) && SceneDb.ObjScene[obj.Index] == Scene &&
            SceneDb.ObjVisible[obj.Index];

        void Include(DbId obj, bool projectile, int? program, DbId source = default, int part = -1)
        {
            if (Presented(obj) && included.Add(obj)) queue.Enqueue((obj, projectile, program, source, part));
        }

        foreach (var (serial, obj) in _effectModels)
            Include(obj, f.Projectile(serial), null);
        foreach (var light in _viewLights.Values)
            if (Presented(light.Parent) && Presented(light.Object) && SceneDb.ObjAttachTo[light.Object.Index] == light.Parent)
                Include(light.Object, false, light.Program);
        if (queue.Count == 0) return;
        if (f.First) f.Missing("effect_initial_age");

        // Attachment identity is independent of an effect's origin. A missile
        // in flight can survive its caster and a reference may ride its target.
        foreach (var body in _actors.Values)
            if (body.Posed && !body.AdmissionOpen && Presented(body.Root))
                foreach (var piece in body.Pieces)
                    if (Presented(piece)) bodies.Add(piece, body);

        object? Attachment(int o)
        {
            var parent = SceneDb.ObjAttachTo[o];
            if (parent.IsNull) return null;
            string? owner = null, piece = null;
            int at = SceneDb.ObjAttachPart[o];
            if (included.Contains(parent)) owner = f.Id("fx", parent);
            else if (bodies.TryGetValue(parent, out var body))
            {
                owner = f.Id(body.IsItem ? "item" : "actor", body.Root);
                // A socket located through the root may be on a graft.
                if ((uint)at < SceneDb.MaxParts && SceneDb.Parts.LiveAt(at) &&
                    bodies.TryGetValue(SceneDb.PartObj[at], out var actual) && actual == body)
                    piece = f.Id("piece", SceneDb.PartObj[at]);
            }
            else if (Presented(parent) && !_unposed.Contains(parent) && _props.ContainsValue(parent))
                owner = f.Id("prop", parent);
            if (owner == null) f.Missing("effect_attachment_owner");
            return new { owner, piece, socket = SceneDb.ObjAttachNode[o], mode = SceneDb.ObjAttachMode[o] };
        }

        while (queue.TryDequeue(out var entry))
        {
            DbId obj = entry.Object;
            int o = obj.Index;
            string id = f.Id("fx", obj);
            if (entry.Projectile) f.Missing("projectile_impacts");
            int first = SceneDb.ObjPartFirst[o];
            var parts = new object[SceneDb.ObjPartCount[o]];
            for (int i = 0; i < parts.Length; ++i)
            {
                int p = first + i;
                if (!SceneDb.Parts.LiveAt(p) || SceneDb.PartObj[p] != obj)
                    throw new InvalidDataException("Stale effect part at presentation.");
                PartKind kind = SceneDb.PartKindOf[p];
                if (kind == PartKind.Emitter) f.Missing("particle_seeds");
                if (kind == PartKind.Reference)
                {
                    var child = SceneDb.PartRefObj[p];
                    if (SceneDb.Objects.Valid(child) && SceneDb.ObjSeamAppendOwner[child.Index] == obj)
                        Include(child, false, null, obj, p);
                }
                // The impact owner can set individual local part poses outside
                // the clip. Copy values only, never the live part or model.
                parts[i] = new
                {
                    node = SceneDb.NodeNameOf(p), kind = kind.ToString(),
                    pose = f.Pose(SceneDb.PartPos[p], SceneDb.PartRot[p], SceneDb.PartScale[p], "parent-local"),
                    geometryEnabled = SceneDb.PartEnabled[p], alpha = SceneDb.PartAlpha[p],
                    fade = SceneDb.PartFade[p], selfIllumination = SceneDb.PartSelfIllum[p]
                };
            }

            var reference = entry.Source.IsNull ? null : new
            {
                owner = f.Id("fx", entry.Source),
                node = SceneDb.NodeNameOf(entry.SourcePart),
                reattachable = PartTree.NodeOf(entry.SourcePart)?.Reference?.Reattachable
            };
            var world = SceneDb.ObjWorld[o];
            f.Put("fx", id, new
            {
                resource = f.Model(obj), visible = true, projectile = entry.Projectile,
                lightProgram = entry.LightProgram, reference, attachment = Attachment(o),
                tint = SceneDb.ObjTint[o], emissive = SceneDb.ObjEmissive[o], parts
            }, f.Pose(world.Translation, DbAnim.RotOf(world), DbAnim.ScaleOf(world)));
            CaptureDirectorRuns(f, obj, id);
        }
    }
}
