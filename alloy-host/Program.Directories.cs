using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static partial class Program
{
    internal static string ConfigureDirectories(bool freshCache = false, string? profile = null, string? dataRoot = null)
    {
        var data = dataRoot ?? Path.Combine(Path.GetDirectoryName(typeof(Program).Assembly.Location)!, "host-data");
        Directory.CreateDirectory(data);
        var logs = Directory.CreateDirectory(Path.Combine(data, "logs")).FullName;
        // A cold bake check must not delete or consume the live client's cache.
        var cache = freshCache ? Path.Combine(data, "bake-checks", Guid.NewGuid().ToString("N"))
                               : Path.Combine(data, "cache");
        string? HostFolder(string alias) => alias switch
        {
            "LOGS" => logs,
            "CACHE" => cache,
#if NWNANALOG_STANDALONE
            "MODELCOMPILER" => Path.Combine(profile ?? data, "modelcompiler"),
#endif
            _ => null
        };
        if (profile != null)
        {
            if (!Path.IsPathFullyQualified(profile)) throw new ArgumentException("Expected an absolute CX settings directory.");
            Directory.CreateDirectory(profile);
        }
        // A client opts into diagnostics through CX itself. Device checks can
        // publish fixture bounds before the first real world has been seen.
        EngineLink.Wire(() => profile ?? data, HostFolder, () => profile != null);
        // Settle only our own folders. Leave the player's profile alone.
        if (!UserFolders.Settle(HostFolder, data, logs, new ExtenderLog()))
            throw new InvalidOperationException("Alloy refused the local host directories.");
        return logs;
    }
}
