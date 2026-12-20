using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// The same renderer startup and shadow slot as the live world.
internal static class CasterStartupCheck
{
    internal static string Run(string key)
    {
        bool armed = false;
        var log = new ExtenderLog { Tap = line =>
        {
            if (line.Contains("CasterPass: armed --", StringComparison.Ordinal)) armed = true;
            Console.Error.WriteLine(line);
        }};
        // Only CX arena ranges can be used without the original game.
        if (Native.Sym(SymbolMap.PrimTypeTranslationTable) != IntPtr.Zero)
            throw new InvalidOperationException("This probe requires the standalone executable.");
        using var resources = new CX.MdlCheck.KeyBif(key);
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            TexId previous = default;
            for (int catalog = 0; catalog < 2; ++catalog)
            {
                // Keep one Vulkan device across two independent InstalledScene
                // catalogs. Only the original preview path may request noise.
                TexId current;
                try
                {
                    using var world = new InstalledScene(resources, "plc_x0_jar", log);
                    TexRegistry.StartPreview(world);
                    var noise = FrameSnapshot.StandaloneNoise;
                    current = noise.Id;
                    if (!noise.Asked || current.IsNull || current == previous || TexRegistry.ResrefOf(current) != "solid_noise")
                        throw new InvalidOperationException("Preview did not acquire its own solid_noise.");
                    PresentTarget.Ensure(640, 360);
                    for (int view = 0; view < 2; ++view)
                    {
                        AlloyRenderer.RecordPreview(vk, world, false, 0f);
                        if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld)
                            throw new InvalidOperationException("Caster check lost its offscreen view.");
                        FrameRegistry.Global.Run(FramePhase.PostPresent);
                        if (FrameSnapshot.StandaloneNoise != noise ||
                            !TexRegistry.TryResident(current, out uint name, out _) || !VkTextures.Resident(name))
                            throw new InvalidOperationException("Preview lost its resident solid_noise.");
                        log.Info($"CX caster input {view} module={GameGate.InModule} camera={FrameInputs.HasCamera} " +
                            $"focus={FrameInputs.HasFocus} records={AlloyRenderer.OrderCount} armed={armed} " +
                            $"catalog={catalog} solid_noise={current.Value} name={name}");
                    }
                    if (!armed || !FrameInputs.HasFocus || AlloyRenderer.OrderCount == 0)
                        throw new InvalidOperationException("Stock caster service unavailable for the installed world.");
                }
                finally { TexRegistry.EndPreview(); }
                var retired = FrameSnapshot.StandaloneNoise;
                if (retired.Asked || !retired.Id.IsNull || TexRegistry.Valid(current))
                    throw new InvalidOperationException("Preview retained solid_noise after catalog retirement.");
                previous = current;
            }
            return "CX caster startup accepted. Live area bake and retirement checks still required.";
        }
        finally { AlloyRenderer.CloseDevice(); }
    }
}
