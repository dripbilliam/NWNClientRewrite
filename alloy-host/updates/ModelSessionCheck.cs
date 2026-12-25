using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.Upgrade;

internal static class ModelSessionCheck
{
    internal static void Run(SessionCatalog source, ExtenderLog log)
    {
        const string name = "plc_x0_jar";
        ModelCache.Attach(log);
        long over = ModelCache.OverReleases, recovered = ModelCache.Recovered;
        int reads = source.ModelReads;
        source.InstallModels();
        try
        {
            if (ModelCache.Acquire("locmissing", out string? absent) != null ||
                string.IsNullOrEmpty(absent) || source.ModelReads != reads)
                throw new InvalidDataException("Missing model was not rejected before I/O.");
            if (ModelCache.Acquire("locbad", out string? invalid) != null ||
                string.IsNullOrEmpty(invalid) || ModelCache.FindModel("locbad") != null ||
                source.ModelReads != reads + 1 || ModelCache.Recovered != recovered)
                throw new InvalidDataException("Broken MDL did not fail in its worker.");
            ModelDef first = ModelCache.Acquire(name, out string? why)
                ?? throw new InvalidDataException($"Installed model unavailable: {why}");
            try
            {
                ModelDef shared = ModelCache.Acquire(name.ToUpperInvariant())
                    ?? throw new InvalidDataException("Missing shared model.");
                try
                {
                    if (!ReferenceEquals(first, shared) || source.ModelReads != reads + 2 ||
                        ModelCache.RefsOf(first) != 2 || first.Nodes.Length != 14)
                        throw new InvalidDataException("Expected a single shared installed MDL.");
                }
                finally { ModelCache.Release(shared); }
                DbFeed.ModuleEdge(log);
                if (ModelCache.FindModel(name) != null || !ModelCache.Holds(first) ||
                    ModelCache.RefsOf(first) != 1 || ModelCache.Resident != 0)
                    throw new InvalidDataException("CX lost the held model or kept its old lookup.");
                ModelDef next = ModelCache.Acquire(name, out why)
                    ?? throw new InvalidDataException($"Fresh model unavailable: {why}");
                try
                {
                    if (ReferenceEquals(next, first) || next.ContentHash != first.ContentHash ||
                        source.ModelReads != reads + 3 || ModelCache.RefsOf(next) != 1)
                        throw new InvalidDataException("Model generation was not renewed.");
                }
                finally { ModelCache.Release(next); }
            }
            finally { ModelCache.Release(first); }
            if (ModelCache.Holds(first) || ModelCache.OverReleases != over || ModelCache.Recovered != recovered)
                throw new InvalidDataException("Detached model lifetime failed.");
        }
        finally
        {
            try { DbFeed.ModuleEdge(log); }
            finally { ModelCache.SetSource(null); }
        }
        if (ModelCache.Source != null || ModelCache.Resident != 0 || ModelCache.Finished != 0)
            throw new InvalidDataException("Model source did not close.");
        Console.WriteLine($"CX model generation verified: {name}, {source.ModelReads - reads} worker reads including invalid MDL.");
    }
}
