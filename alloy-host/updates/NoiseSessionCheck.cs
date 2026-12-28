using CX.Alloy;
using CX.Alloy.Db;
using CX.Graphics;

namespace NWNAnalog.Upgrade;

internal static class NoiseSessionCheck
{
    internal static bool Masked => Environment.GetEnvironmentVariable("NWNANALOG_CHECK_MISSING_NOISE") == "1";

    internal static TexId Current()
    {
        var (asked, id) = FrameSnapshot.StandaloneNoise;
        if (!asked || !TexRegistry.Valid(id) || TexRegistry.ResrefOf(id) != "solid_noise")
            throw new InvalidDataException("CX lost its noise texture request.");
        if (Masked)
        {
            if (!TexRegistry.Final(id) || TexRegistry.TryResident(id, out _, out _) || FrameSnapshot.Noise != 0)
                throw new InvalidDataException("CX used an absent or stale noise texture.");
            return id;
        }
        if (!TexRegistry.TryResident(id, out uint name, out _) || !VkTextures.Resident(name))
            throw new InvalidDataException("CX has no resident solid_noise for this session.");
        return id;
    }

    private static void Released(TexId previous)
    {
        var (asked, id) = FrameSnapshot.StandaloneNoise;
        if (asked || !id.IsNull || TexRegistry.Valid(previous))
            throw new InvalidDataException("CX kept a stale noise request after retirement.");
        TexRegistry.RequireRetiredTable();
    }

    internal static void Reopen(TexId previous, SessionCatalog source, SessionCatalog next)
    {
        Released(previous);
        // Limit this one negative case to the installed DDS used by the upload check.
        var missing = new MaterialInputCheck.FileSource("locfile", source.FileLocation("locfile", 2033),
            source.StorageKind("locfile", 2033));
        TexRegistry.SessionSource = missing;
        TexId refused;
        try
        {
            if (FrameSnapshot.OwnNoise() != 0)
                throw new InvalidDataException("Noise appeared without a catalog entry.");
            var state = FrameSnapshot.StandaloneNoise;
            refused = state.Id;
            if (!state.Asked || refused.IsNull || !TexRegistry.Final(refused))
                throw new InvalidDataException("Missing noise was not refused.");
        }
        finally
        {
            TexRegistry.SessionSource = null;
            TexRegistry.ModuleEdge();
        }
        Released(refused);
        TexRegistry.SessionSource = source;
        try
        {
            TexId replacement = Acquire();
            if (replacement == previous || replacement == refused) throw new InvalidDataException("Reused a retired texture ID.");
            TexRegistry.SessionSource = next;
            TexRegistry.ModuleEdge();
            Released(replacement);
            TexId current = Acquire();
            if (current == replacement || current == previous)
                throw new InvalidDataException("Reused an earlier noise generation.");
            // Match the live area departure order, before dropping the catalog.
            FrameSnapshot.ReleaseStandaloneNoise();
            TexRegistry.ModuleEdge();
            Released(current);
            Console.WriteLine($"CX noise lifetime verified: {previous.Value} -> {replacement.Value} -> {current.Value}");
        }
        finally
        {
            TexRegistry.SessionSource = null;
            TexRegistry.ModuleEdge();
        }
        // Only exact item sheets verified during the bar and inventory draws may
        // precede this check. Neither catalog may read a raster for noise.
        if (source.RasterReads != source.VerifiedFrameReads || next.RasterReads != 0)
            throw new InvalidDataException("Noise was read by the host.");
    }

    private static TexId Acquire()
    {
        FrameSnapshot.OwnNoise();
        long deadline = Environment.TickCount64 + 12000;
        while (TexRegistry.InFlight != 0 || TexRegistry.FastInFlight != 0)
        {
            TexRegistry.Drain();
            TexRegistry.Tick();
            if (Environment.TickCount64 > deadline) throw new TimeoutException(TexRegistry.Note());
            Thread.Sleep(1);
        }
        TexRegistry.CheckCatalogAccess();
        TexId id = Current();
        if ((FrameSnapshot.OwnNoise() == 0) != Masked || Current() != id)
            throw new InvalidDataException("A repeated noise lookup changed the texture.");
        return id;
    }
}
