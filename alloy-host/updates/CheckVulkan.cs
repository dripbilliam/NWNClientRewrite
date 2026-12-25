using CX.Alloy;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;

namespace NWNAnalog.Upgrade;

internal static class CheckVulkan
{
    public static void Main(string[] args)
    {
        var lines = new System.Collections.Concurrent.ConcurrentQueue<string>();
        bool golden = args is ["--gpu"];
        var log = new ExtenderLog();
        if (!golden) log.Tap = s => { lines.Enqueue(s); Console.WriteLine(s); };
        string profile = Directory.CreateTempSubdirectory("cx-vulkan-").FullName;
        string logs = Path.Combine(profile, "logs");
        if (!UserFolders.Settle(k => k == "LOGS" ? logs : null, profile, logs, log, ExtenderLog.MoveTo))
            throw new InvalidOperationException("Failed to isolate CX logs");
        RustHost.Attach(log);
        KnobGroup.Log = log;
        ShaderResource.Attach();
        if (args is ["--pressure", "5" or "10" or "20"])
        {
            ResidencyCheck.Run(log, int.Parse(args[1], System.Globalization.CultureInfo.InvariantCulture));
            return;
        }
        if (args.Length != 0 && !golden) throw new ArgumentException("Expected --gpu or --pressure 5, 10 or 20");
        if (golden)
        {
            Console.WriteLine($"GPU check log in {logs}");
            GpuGolden.SelfCheck(log);
            Console.WriteLine($"Skipped {Checker.Skipped}");
            if (!new Checker(log).ExpectFlushed() || !ExtenderLog.TailHas("GpuGolden.SelfCheck: passed"))
                throw new InvalidOperationException("GPU suite failed");
            return;
        }
        VkNative.LayoutSelfCheck(log);
        RequirePass("VkNative.LayoutSelfCheck");
        if (VkBackend.Refusal(log) is string why) throw new InvalidOperationException(why);
        VulkanToolchain.SelfCheck(log);
        RequirePass("VulkanToolchain.SelfCheck");
        VkBackend.SelfCheck(log);
        RequirePass("VkBackend.SelfCheck");
        int phases = VkBackend.FsrPhaseCount(1280, 1920);
        if (phases <= 0) throw new InvalidOperationException("FidelityFX is disabled");
        Console.WriteLine($"CX reported {phases} FidelityFX phases");

        for (int i = 0; i < 2; i++)
        {
            var device = AlloyDevice.Vulkan(log) ?? throw new InvalidOperationException("Device creation failed");
            try
            {
                Console.WriteLine($"Opened Vulkan device {i + 1} with {device.Caps.MaxTextureSize} max texture size");
                if (device != AlloyDevice.Vulkan(log) || device != AlloyDevice.VulkanMade)
                    throw new InvalidOperationException("Unexpected device replacement");
                if (device.Caps.MaxTextureSize < 1) throw new InvalidOperationException("Empty caps");
            }
            finally { AlloyDevice.Forget(); }
            if (AlloyDevice.VulkanMade != null || device.Handle != IntPtr.Zero)
                throw new InvalidOperationException("Live device after teardown");
        }
        if (Checker.Skipped != 0 || lines.Any(s => s.Contains("never handed back", StringComparison.Ordinal))
            || Count("VkBackend: copy check PASSED") != 2 || Count("VkBackend: tally check PASSED") != 2
            || Count("VkBackend: disposed") != 2)
            throw new InvalidOperationException("Incomplete Vulkan checks or teardown");

        CX.Alloy.Db.MeshArena.SelfCheck(log);
        RequirePass("MeshArena.SelfCheck");

        int Count(string text) => lines.Count(s => s.StartsWith(text, StringComparison.Ordinal));

        void RequirePass(string suite)
        {
            if (!lines.Contains(suite + ": passed")) throw new InvalidOperationException(suite);
        }
    }
}
