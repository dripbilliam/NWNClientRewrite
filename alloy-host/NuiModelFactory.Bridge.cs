using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static unsafe DbId NewNuiModel(string resref, NewAurObjectFn factory)
    {
        if (factory == null) throw new InvalidOperationException("Missing CX preview model factory.");
        nint shell = NuiModelTarget.NewModel(resref, factory);
        if (shell == 0) return default;
        DbId model = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(model)) throw new InvalidOperationException("Invalid CX NUI model shell.");
        // CX can return an object with no model or a failed part tree. Never
        // admit that object as the target of a server image.
        if (SceneDb.ObjModel[model.Index] == null || SceneDb.ObjPartCount[model.Index] == 0)
        {
            ObjectSlots.DestroyRecord(model);
            return default;
        }
        return model;
    }
}
