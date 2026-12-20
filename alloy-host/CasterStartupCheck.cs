using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// The same renderer startup and shadow slot as the live world.
internal static class CasterStartupCheck
{
    // Leave one real Vulkan upload between the renderer's Drain and the
    // game thread's Tick. The ordinary module edge must dispose of it.
    private static (TexId Id, uint Name, ulong Handle) UnfiledUpload(ExtenderLog log)
    {
        const string texture = "tcn01_stone20";
        if (TexRegistry.InFlight != 0 || TexRegistry.FastInFlight != 0)
            throw new InvalidOperationException("Preview has unfinished work before the late upload.");
        int owners = TexRegistry.CountOwners().References;
        var id = TexRegistry.Acquire(texture, TexKind.Plain, priority: false);
        try
        {
            if (id.IsNull || TexRegistry.StateOf(id) != TexState.Loading || TexRegistry.InFlight != 1 ||
                TexRegistry.CountOwners().References != owners + 1)
                throw new InvalidOperationException($"Expected a fresh {texture} decode for this catalog.");
            long deadline = Environment.TickCount64 + 5000;
            while (TexRegistry.InFlight != 0)
            {
                TexRegistry.Drain();
                if (TexRegistry.InFlight == 0) break;
                if (Environment.TickCount64 >= deadline) throw new TimeoutException($"CX did not upload {texture}.");
                Thread.Sleep(1);
            }
            var upload = TexRegistry.PendingCatalogUpload(id);
            if (TexRegistry.FastInFlight != 1 || TexRegistry.StateOf(id) != TexState.Loading ||
                TexRegistry.Resident(id) || !VkTextures.Resident(upload.Name) || VkTextures.Bytes(upload.Name) <= 0 ||
                VkTextures.HandleOf(upload.Name) != upload.Handle || VkTextures.IndexOfHandle(upload.Handle) == 0)
                throw new InvalidOperationException($"Expected an unfiled resident Vulkan upload for {texture}.");
            log.Info($"CX pending {texture} id={id.Value} name={upload.Name} bytes={upload.Bytes}");
            return (id, upload.Name, upload.Handle);
        }
        finally { TexRegistry.Release(id); }
    }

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
            TexId previous = default, priorUpload = default;
            for (int catalog = 0; catalog < 2; ++catalog)
            {
                // Keep one Vulkan device across two independent InstalledScene
                // catalogs. Only the original preview path may request noise.
                TexId current;
                (TexId Id, uint Name, ulong Handle) late;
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
                    late = UnfiledUpload(log);
                    if (late.Id == priorUpload || TexRegistry.StateOf(late.Id) != TexState.Idle ||
                        TexRegistry.FastInFlight != 1 || !VkTextures.Resident(late.Name))
                        throw new InvalidOperationException("The pending upload was not left for the module edge.");
                }
                finally { TexRegistry.EndPreview(); }
                var retired = FrameSnapshot.StandaloneNoise;
                if (retired.Asked || !retired.Id.IsNull || TexRegistry.Valid(current))
                    throw new InvalidOperationException("Preview retained solid_noise after catalog retirement.");
                if (TexRegistry.Valid(late.Id) || VkTextures.Has(late.Name) || VkTextures.IndexOfHandle(late.Handle) != 0 ||
                    TexRegistry.InFlight != 0 || TexRegistry.FastInFlight != 0 || TexRegistry.CountOwners().References != 0 ||
                    vk.Faults != 0 || vk.HostFrameHeld)
                    throw new InvalidOperationException("The preview retained a stale texture, Vulkan image or job.");
                previous = current;
                priorUpload = late.Id;
            }
            return "CX caster startup accepted. Live area bake and retirement checks still required.";
        }
        finally { AlloyRenderer.CloseDevice(); }
    }
}
