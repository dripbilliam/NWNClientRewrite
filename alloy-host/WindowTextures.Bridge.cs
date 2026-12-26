#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;

namespace CX.Ui;

// The original string overload requires a CAurTexture and its GL name.
// A standalone window already owns a registry reference or a CX upload.
public static unsafe partial class TextRig
{
    internal static int ResolveSized(TexId id, out int w, out int h)
    {
        w = h = 0;
        if (!TexRegistry.Valid(id) || TexRegistry.Final(id))
            throw new InvalidOperationException("Lost CX window texture.");
        if (!TexRegistry.TryResident(id, out uint texture, out _)) return 0;
        if (TexRegistry.KindOf(id) != TexKind.Plain)
            throw new InvalidOperationException("Unexpected window texture kind.");
        return ResolveSized(texture, out w, out h);
    }

    internal static int ResolveSized(uint texture, out int w, out int h)
    {
        w = h = 0;
        var image = VkTextures.Image(unchecked((int)texture));
        if (image.IsNull || !VkTextures.Resident(texture)) return 0;
        if (AlloyDevice.VulkanMade is not { } vk || !vk.DescOf(image, out var desc))
            throw new InvalidOperationException("Missing native window image.");
        w = desc.W;
        h = desc.H;
        return unchecked((int)texture);
    }
}
#endif