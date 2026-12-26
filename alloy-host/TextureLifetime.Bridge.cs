namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    internal static bool HasRemints { get { lock (_gate) return _reminted.Count != 0; } }

    internal static bool SamplersReady()
    {
        CheckCatalogAccess();
        lock (_lock) return _samplerQ.Count == 0;
    }

    // CountOwners reports the active scene. Retirement also has to account for
    // detached owners and idle images that have left that scene.
    internal static void RequireRetiredTable()
    {
        lock (_lock)
        {
            if (cxrs_tex_live(_tbl) == 0 && cxrs_tex_idle_head(_tbl) < 0) return;
            for (int i = 1; i < _highCache; ++i)
                if (_state[i] != TexState.Free)
                    throw new InvalidOperationException($"Texture {_resref[i]} still held after module retirement ({cxrs_tex_slot_refs(_tbl, i)} references).");
            throw new InvalidOperationException("CX texture slots remain after module retirement.");
        }
    }
}
