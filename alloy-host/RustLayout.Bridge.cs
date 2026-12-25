#if NWNANALOG_STANDALONE
namespace CX.Framework;

// Check the library actually loaded into this process before CX follows any record pointer.
public static unsafe partial class RustHost
{
    internal static void RequireStandaloneRecords()
    {
        string name = CurrentBuildMeta(out bool matched, out uint stamp, out nuint unresolved, out nuint missing);
        if (matched || stamp != 0 || name.Length != 0 || EngineLayout.KeyOk || ClientBuilds.Current != null)
            throw new InvalidDataException("Standalone startup cannot select an original game executable.");
        if (missing != 0 || unresolved != 0 || EngineLayout.MissingCount != 0 || EngineLayout.UnresolvedCount != 0)
            throw new InvalidDataException($"Incomplete record layouts. Rust missing {missing}, unresolved {unresolved}. " +
                $"Managed missing {EngineLayout.MissingCount}, unresolved {EngineLayout.UnresolvedCount}.");
    }
}
#endif
