using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.Upgrade;

internal static class ModelSessionCheck
{
    private static void CheckRestHooks()
    {
        // Independent references from nameplate_pixels_check.gd and
        // blocker-asset-base-models-v1.json, before any world transform.
        foreach (var (name, hook, expected) in new[] {
            ("c_dummy", "HeadConjure", new Vector3(0, -.233786f, 3.01745f)),
            ("plc_u02", "u02_head_hit", new Vector3(.00398437f, .0108252f, .533898f)) })
        {
            var model = ModelCache.Acquire(name) ?? throw new InvalidDataException($"Missing {name}.");
            try
            {
                int node = model.Find(hook);
                if (node < 0 || model.Nodes[node].Parent < 0)
                    throw new InvalidDataException($"Missing child hook {hook}.");
                var at = DbAnim.ModelRestPosition(model, node);
                if (!float.IsFinite(at.LengthSquared()) || Vector3.Distance(at, expected) >= .001f)
                    throw new InvalidDataException($"Wrong {hook} rest position {at}.");
                Console.WriteLine($"CX model hook {name} {hook}={at}");
            }
            finally { ModelCache.Release(model); }
        }

        foreach (string resource in new[] { "ctl_ig_btn_pvp", "ctl_opt_btn_key", "ctl_pre_btn_char",
            "ctl_cg_btn_snds", "ctl_cg_btn_famil", "ctl_cg_btn_dom", "ctl_cg_btn_feat",
            "ctl_cg_btn_skill", "ctl_cg_btn_class" })
        {
            var row = ModelCache.Acquire(resource) ?? throw new InvalidDataException($"Missing {resource}.");
            try
            {
                int next = row.Find("next");
                if (next < 0) throw new InvalidDataException($"Missing next hook in {resource}.");
                var at = DbAnim.ModelRestPosition(row, next);
                if (!float.IsFinite(at.LengthSquared()) || at.Y >= 0 ||
                    (resource == "ctl_ig_btn_pvp" && MathF.Abs(at.Y + .31f) > .001f))
                    throw new InvalidDataException($"Invalid next hook in {resource}: {at}.");
                Console.WriteLine($"CX model hook {resource} next={at}");
            }
            finally { ModelCache.Release(row); }
        }
    }

    internal static void Run(SessionCatalog source, ExtenderLog log)
    {
        const string name = "plc_x0_jar";
        ModelCache.Attach(log);
        long over = ModelCache.OverReleases, recovered = ModelCache.Recovered;
        int reads = source.ModelReads;
        int generationReads;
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
            generationReads = source.ModelReads - reads;
            CheckRestHooks();
            if (ModelCache.OverReleases != over || ModelCache.Recovered != recovered)
                throw new InvalidDataException("Unexpected recovery or release of an installed hook model.");
        }
        finally
        {
            try { DbFeed.ModuleEdge(log); }
            finally { ModelCache.SetSource(null); }
        }
        if (ModelCache.Source != null || ModelCache.Resident != 0 || ModelCache.Finished != 0)
            throw new InvalidDataException("Model source did not close.");
        Console.WriteLine($"CX model generation verified: {name}, {generationReads} worker reads including invalid MDL.");
    }
}
