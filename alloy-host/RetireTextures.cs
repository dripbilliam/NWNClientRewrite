using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal static class TextureRetirement
{
    // A world departs before its source. Previews can close the source
    // directly, and pregame catalogs never enter the module gate.
    internal static bool LeaveModule()
    {
        if (!CX.Framework.GameGate.InModule) return false;
        using var leave = WorkTrace.Begin("resource.texture.leaveModule");
#if NWNANALOG_STANDALONE
        LiveClient.ReleaseReadoutArt();
        WindowInputs.ReleaseSession();
#else
        CX.Framework.GameGate.InModule = false;
#endif
        return CX.Alloy.AlloyRenderer.RetireStandaloneModule();
    }

    // ModuleEdge invalidates idle slots. A detached slot, however, can still accept
    // an arrival until its final owner releases it. Never service such a slot here.
    internal static void Complete()
    {
        using var retirement = WorkTrace.Begin("resource.texture.retirement");
        TexRegistry.RequireRetiredTable();
        long deadline = Environment.TickCount64 + 10000;
        // Keep the old source alive. CX checks generations, recycles decoder output,
        // rejects obsolete receipts and frees their GPU names on the next Drain.
        TexRegistry.Drain();
        while (TexRegistry.InFlight != 0 || TexRegistry.FastInFlight != 0 || TexRegistry.HasRemints)
        {
            TexRegistry.Tick();
            TexRegistry.Drain();
            if (TexRegistry.InFlight == 0 && TexRegistry.FastInFlight == 0) break;
            if (Environment.TickCount64 >= deadline)
                throw new TimeoutException($"CX texture retirement stalled with {TexRegistry.InFlight} jobs and {TexRegistry.FastInFlight} previews or receipts.");
            Thread.Sleep(1);
        }
        TexRegistry.RequireRetiredTable();
    }
}
