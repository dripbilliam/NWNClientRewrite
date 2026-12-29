#if NWNANALOG_STANDALONE
using System;
using CX.Alloy.Db;

namespace CX.Alloy;

internal static unsafe partial class AlloyEnvMap
{
    // GENERAL.EnvMap arrives at the area edge. The first world frame owns adoption.
    internal static void StandaloneTileSet(ReadOnlySpan<byte> resref)
    {
        if (_tileSetSlot != null || _wanted == null || _resref == null || _fallback == null ||
            TexRegistry.SessionSource == null || TexRegistry.CatalogReader == null)
            throw new InvalidOperationException("No standalone tileset catalog is attached.");
        if (resref.Length >= ResRefBytes || resref.Contains((byte)0))
            throw new ArgumentException("Invalid tileset environment CResRef.", nameof(resref));

        Span<byte> name = stackalloc byte[ResRefBytes];
        name.Clear();
        resref.CopyTo(name);
        _armed = true;
        fixed (byte* p = name) Want(p);
    }

    internal static void DisconnectStandalone()
    {
        if (_tileSetSlot != null || !_armed) return;
        _armed = false;
        Want(null);
        Copy(null);
        _dirty = _missing = _onFallback = false;
        Hold();
    }
}
#endif
