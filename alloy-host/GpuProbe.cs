using CX.Framework;
using CX.Graphics.Rhi;

namespace CX.Alloy;

internal static partial class GpuGolden
{
    internal static string RunHostGpuProbe()
    {
        // Require the recorded results up front. Upstream's self-check writes a
        // new recording when missing, which a verifier should never do.
        foreach (var name in new[] { "wall", "materials", "ring", "doorway", "crowd" })
        {
            string key = $"golden/DeferredWalk.{name}.bin";
            if (DwResource(key)?.Length != DwW * DwH * 4 * sizeof(ushort))
                throw new InvalidDataException($"Missing or invalid embedded reference {key}.");
        }

        var log = new ExtenderLog { Tap = Console.Error.WriteLine };
        var check = new Checker(log, "NWNAnalog.AlloyHost");
        var vk = VkBackend.TryCreate(log)
            ?? throw new InvalidOperationException("Alloy could not create a Vulkan device.");
        try
        {
            DeferredWalkSelfCheck(vk, check, log);
            if (vk.Faults != 0) throw new InvalidOperationException($"Alloy reported {vk.Faults} Vulkan faults.");
            if (!check.Ok) throw new InvalidDataException("Upstream Alloy deferred walk checks failed.");
            return "Alloy Vulkan deferred walk passed all upstream scenes.";
        }
        finally
        {
            vk.Dispose();
        }
    }
}
