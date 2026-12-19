using CX.Alloy;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

// Read-only diagnostics for an explicitly selected resource. Use the backend's
// original bytes and CX's published recipes. Never acquire an extra reference.
internal sealed partial class LiveArea
{
    internal object? TracedPlacementTexture()
    {
        if (_resources.TraceDigest == null) return null;
        int uses = 0;
        uint image = 0;
        foreach (var obj in _props.Values)
        {
            if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != Scene) continue;
            int first = SceneDb.ObjPartFirst[obj.Index], end = first + SceneDb.ObjPartCount[obj.Index];
            for (int part = first; part < end; ++part)
            {
                int recipe = SceneDb.PartRecipe[part];
                if (recipe < 0) continue;
                for (int slot = 0; slot < DrawRecipe.TexSlots; ++slot)
                {
                    var id = DrawRecipe.Tex(recipe, slot);
                    if (id.IsNull || TexRegistry.ResrefOf(id) != _resources.TraceName) continue;
                    if (!TexRegistry.TryResident(id, out var name, out var handle) || handle == 0 ||
                        !VkTextures.Resident(name) || (uses != 0 && image != name)) return null;
                    image = name;
                    ++uses;
                }
            }
        }
        if (uses == 0 || AlloyDevice.VulkanMade is not { } vk ||
            !vk.DescOf(VkTextures.Image((int)image), out var info)) return null;
        return new
        {
            resref = _resources.TraceName, sha256 = _resources.TraceDigest, reads = _resources.TraceReads,
            image, uses, width = info.W, height = info.H, levels = info.Mips
        };
    }
}
