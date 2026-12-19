using CX.Alloy;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class Program
{
    internal static string ConfigureDirectories(bool freshCache = false)
    {
        var data = Path.Combine(Path.GetDirectoryName(typeof(Program).Assembly.Location)!, "host-data");
        Directory.CreateDirectory(data);
        var logs = Directory.CreateDirectory(Path.Combine(data, "logs")).FullName;
        // A cold bake check must not delete or consume the live client's cache.
        var cache = freshCache ? Path.Combine(data, "bake-checks", Guid.NewGuid().ToString("N"))
                               : Path.Combine(data, "cache");
        string? HostFolder(string alias) => alias switch
        {
            "LOGS" => logs,
            "CACHE" => cache,
            _ => null
        };
        EngineLink.Wire(() => data, HostFolder, static () => false);
        // Settle only our own folders. Leave the player's profile alone.
        if (!UserFolders.Settle(HostFolder, data, logs, new ExtenderLog()))
            throw new InvalidOperationException("Alloy refused the local host directories.");
        return logs;
    }

    private static int Main(string[] args)
    {
        if (args is not (["--check-weather"] or ["--check-scene"] or ["--check-raster"] or ["--check-raster", _] or
            ["--check-raster-loader"] or ["--check-raster-loader", _] or ["--check-raster-gpu", _, _] or
            ["--check-gpu"] or ["--check-casters", _] or ["--check-viewport", _] or ["--check-model", _, _] or ["--check-stream", _] or ["--check-present", _] or ["--check-draw", _, _] or ["--show", _, _]))
        {
            Console.Error.WriteLine("Usage: NWNAnalog.AlloyHost --check-scene | --check-weather | (--check-raster | --check-raster-loader) [specular.tga] | --check-raster-gpu <specular.tga> <base.key> | --check-gpu | --check-casters <base.key> | --check-viewport <base.key> | --check-stream <base.key> | --check-present <base.key> | (--check-model | --check-draw | --show) <base.key> <resref>");
            return 2;
        }

        try
        {
            ConfigureDirectories();
            Console.WriteLine(args[0] switch
            {
                "--check-scene" => SceneProbe.Run(),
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
