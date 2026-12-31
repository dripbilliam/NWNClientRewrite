using System.Text;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The registered seam builds each referenced model before attaching it.
    // Validate the active catalog ancestry here, while an invalid back-edge
    // can still be refused. Do not throw through the unmanaged factory.
    private sealed class ReferenceAdmission : IDisposable
    {
        private readonly Action<DbId, int, string> _create = PartTree.OnReference
            ?? throw new InvalidOperationException("CX object references are not registered.");
        private readonly HashSet<ModelDef> _parents = new(ReferenceEqualityComparer.Instance);
        private readonly bool _reload;
        private InvalidDataException? _error;

        internal ReferenceAdmission(bool reload = false)
        {
            _reload = reload;
            PartTree.OnReference = Admit;
        }

        public void Dispose() => PartTree.OnReference = _create;

        private void Admit(DbId owner, int part, string name)
        {
            var model = SceneDb.PartModel[part];
            if (model == null || _parents.Count >= SceneDb.PieceWalkCap - 1 || !_parents.Add(model))
            {
                _error ??= new InvalidDataException($"Cyclic or over-depth object reference to {name}.mdl.");
                return;
            }
            try
            {
                RequireChildSlot(owner);
                using var request = WorkTrace.Begin("resource.model.reference", resource: name, value: owner.Value);
                _create(owner, part, name);
                var child = SceneDb.PartRefObj[part];
                if (!SceneDb.Objects.Valid(child))
                    throw new InvalidDataException($"Missing CX reference {name} on {model.Name}.");
                // Reload reuses its root. Validate each new subtree once and
                // let CX continue with the other owners in the same batch.
                if (_reload && _parents.Count == 1) RequireActorModel(child);

                // The game requests the referenced model's default on admission.
                // CX reports a length even when the resolved clip has no run yet.
                if (DbAnim.GetAnimation(child, "default", out _, out float length) == 0 && length >= 0 &&
                    !RequestAnimation(child, "default", 1f, 0, 0))
                    throw new InvalidDataException($"CX refused the default animation of reference {name}.");
            }
            catch (InvalidDataException error) { _error ??= error; }
            finally { _parents.Remove(model); }
        }

        internal void Check()
        {
            if (_error != null) throw _error;
        }
    }

    private unsafe DbId NewModelObject(string name)
    {
        if (LiveClient.NewAurObject == null) throw new InvalidOperationException("Missing CX object factory.");
        if (name.Contains('\0')) throw new InvalidDataException("Invalid model resref.");
        using var request = WorkTrace.Begin("resource.model.object", resource: name);
        using var references = new ReferenceAdmission();
        var counts = ModelCounts;
        nint shell;
        fixed (byte* key = Encoding.UTF8.GetBytes(name + "\0"))
            shell = LiveClient.NewAurObject((nint)key, 0, 0);
        if (shell == 0) throw new InvalidDataException($"CX refused {name}.mdl.");
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Invalid CX object for {name}.mdl.");
        try
        {
            // These are world objects even if admission fails, a source
            // light has no anchor, or an effect is never shown. Let CX own
            // the complete tree in this area during validation. Release
            // membership until the pose or tile slot actually places it.
            ObjectSlots.JoinScene(obj, shell, Scene, RequireSceneFacade());
            references.Check();
            var model = RequireActorModel(obj);
            TraceModelCounts(counts, model.Name);
            ObjectSlots.JoinScene(obj, shell, default, 0);
            WorkTrace.Event("resource.model.bound", resource: model.Name, result: "created", value: obj.Value);
            return obj;
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }
}
