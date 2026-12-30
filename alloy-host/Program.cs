using CX.Alloy;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static partial class Program
{
    internal static bool FrameMeasurement(string message) =>
        message.StartsWith("CasterPass: [casters]", StringComparison.Ordinal) ||
        message.StartsWith("AlloyRenderer: [alloy] ", StringComparison.Ordinal) ||
        message.StartsWith("VulkanFrame: [slow]", StringComparison.Ordinal) ||
        message.StartsWith("VulkanFrame: [vkgpu]", StringComparison.Ordinal) ||
        message.StartsWith("VulkanFrame: [vkpass]", StringComparison.Ordinal) ||
        message.StartsWith("VulkanFrame: [vkpipe]", StringComparison.Ordinal);

    internal static void PreviewLog(string message)
    {
        if (FrameMeasurement(message) && Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1") return;
        Console.Error.WriteLine(message);
    }

#if NWNANALOG_STANDALONE
    internal static void ConfigureInstalledPreview()
    {
        // These installed scenes submit real views. Run the diagnostic copy
        // refusals separately in check-startup, before the zero-fault client.
        var profile = Path.Combine(Path.GetDirectoryName(typeof(Program).Assembly.Location)!,
            "host-data", "profile-checks", Guid.NewGuid().ToString("N"));
        ConfigureDirectories(profile: profile);
        var log = new ExtenderLog { Tap = PreviewLog };
        RustHost.Attach(log);
        Settings.Load(log);
        KnobGroup.Log = log;
        ShaderResource.Attach();
    }
#endif

    private static int Main(string[] args)
    {
        if (args is not (["--check-frame-drops"] or ["--check-quickbar-profile"] or ["--check-local-windows"] or ["--check-nui-inputs", _, _, _] or ["--check-map-focus", _] or ["--check-inventory-focus"] or ["--check-server-link"] or ["--check-weather"] or ["--check-scene"] or ["--check-vision-clips", _] or ["--check-raster"] or ["--check-raster", _] or
            ["--check-raster-loader"] or ["--check-raster-loader", _] or ["--check-raster-gpu", _, _] or
            ["--check-gpu"] or ["--check-casters", _] or ["--check-viewport", _] or ["--check-model", _, _] or ["--check-stream", _] or ["--check-present", _] or ["--check-draw", _, _] or ["--show", _, _]))
        {
            Console.Error.WriteLine("Usage: NWNAnalog.AlloyHost --check-frame-drops | --check-quickbar-profile | --check-local-windows | --check-nui-inputs <godot_nui_jui.jui> <base.key> <child.json> | --check-map-focus <inputs.json> | --check-inventory-focus | --check-server-link | --check-scene | --check-vision-clips <base.key> | --check-weather | (--check-raster | --check-raster-loader) [specular.tga] | --check-raster-gpu <specular.tga> <base.key> | --check-gpu | --check-casters <base.key> | --check-viewport <base.key> | --check-stream <base.key> | --check-present <base.key> | (--check-model | --check-draw | --show) <base.key> <resref>");
            return 2;
        }

        try
        {
#if NWNANALOG_STANDALONE
            if (args[0] is "--check-frame-drops" or "--check-viewport" or "--check-present" or "--show" or "--check-draw" or "--check-stream" or "--check-nui-inputs")
                ConfigureInstalledPreview();
            else
#endif
            if (args[0] != "--check-quickbar-profile") ConfigureDirectories();
            Console.WriteLine(args[0] switch
            {
#if NWNANALOG_STANDALONE
                "--check-frame-drops" => FrameDropCheck.Run(),
#endif
                "--check-quickbar-profile" => LiveClient.CheckQuickbarProfile(),
                "--check-local-windows" => NuiInputCheck.CheckLocalWindows(),
                "--check-nui-inputs" => NuiInputCheck.Run(args[1], args[2], args[3]),
                "--check-map-focus" => LiveArea.CheckMapFocus(args[1]),
                "--check-inventory-focus" => LiveArea.CheckInventoryFocus(),
                "--check-server-link" => ServerLinkCheck.Run(),
                "--check-scene" => SceneProbe.Run(),
                "--check-vision-clips" => LiveArea.CheckVisionClips(args[1]),
                "--check-weather" => WeatherStartupCheck.Run(),
                "--check-raster" or "--check-raster-loader" => RasterOwnershipCheck.Run(
                    args.Length == 2 ? args[1] : null, args[0] == "--check-raster-loader"),
                "--check-raster-gpu" => RasterGpuProbe.Check(args[1], args[2]),
                "--check-gpu" => GpuGolden.RunHostGpuProbe(),
                "--check-viewport" => ViewportCheck.Run(args[1]),
                "--check-casters" => CasterStartupCheck.Run(args[1]),
                "--show" => AlloyRenderer.ShowInstalled(args[1], args[2]),
                "--check-present" => AlloyRenderer.ShowInstalled(args[1], "plc_x0_jar", hidden: true),
                "--check-stream" => GpuGolden.CheckWorld(args[1], "plc_i05", stream: true),
                "--check-draw" => GpuGolden.CheckWorld(args[1], args[2]),
                "--check-model" => InstalledScene.Check(args[1], args[2]),
                _ => throw new ArgumentException(args[0])
            });
            return 0;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine(error);
            return 1;
        }
    }
}
