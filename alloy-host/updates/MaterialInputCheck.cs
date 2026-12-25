using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using NWNAnalog.AlloyHost;
using CX.Framework;
using CX.MdlCheck;

namespace NWNAnalog.Upgrade;

internal static class MaterialInputCheck
{
    private sealed class Archive(KeyBif key) : IResourceSource
    {
        private readonly int _thread = Environment.CurrentManagedThreadId;
        internal int Reads;
        internal bool Fail;

        public byte[]? Read(string name, ushort type)
        {
            if (_thread != Environment.CurrentManagedThreadId) throw new InvalidOperationException("Wrong thread");
            ++Reads;
            if (Fail) throw new IOException("Catalog unavailable");
            return key.Read(name.ToLowerInvariant(), type);
        }

        public int StorageKind(string name, ushort type) =>
            key.Resources.Contains((name.ToLowerInvariant(), type)) ? 1 : 0;
    }

    private static void Require(bool ok, string message)
    {
        if (!ok) throw new InvalidDataException(message);
    }

    internal static void Run(string path, ExtenderLog log)
    {
        using var key = new KeyBif(path);
        var archive = new Archive(key);
        var materials = key.Resources.Where(r => r.Type == MtrFeed.MtrResType).ToArray();
        var txis = key.Resources.Where(r => r.Type == 2022).ToArray();
        Require(materials.Length > 0 && txis.Length > 0, "Need installed MTR and TXI assets");
        var first = materials.First();
        Require(TexRegistry.ResourceStandIn == null && TexRegistry.SessionSource == null && !MtrFeed.Armed,
            "Unexpected resource owner");
        MtrFeed.Attach(log);
        Require(!MtrFeed.Armed, "MtrFeed started without any catalog");
        TexRegistry.SessionSource = archive;
        try
        {
            foreach (var (name, type) in materials)
            {
                var bytes = TexRegistry.ReadResourceBytes(name, type, out string? why);
                Require(why == null && bytes is { Length: > 0 } && bytes.SequenceEqual(key.Read(name, type)!),
                    $"Incorrect MTR {name} {why}");
            }
            foreach (var (name, type) in txis)
            {
                var text = TexRegistry.ReadResourceText(name, type);
                Require(text == Encoding.ASCII.GetString(key.Read(name, type)!), $"Incorrect TXI {name}");
            }
            Require(TexRegistry.ReadResourceBytes("cx_missing_mtr", first.Type, out var missing) == null &&
                missing == null, "Missing resource was treated as a read error");
            TexRegistry.CheckCatalogAccess();
            Console.WriteLine($"CX read {materials.Length} MTR and {txis.Length} TXI from the installed archive, missing lookup clean.");
            LiveClient.AttachMaterialFeed(log);
            Require(MtrFeed.Armed && MtrDef.Pending(first.Name), "Expected a fresh material feed");

            int before = archive.Reads;
            Task.Run(() => MdlParser.MaterialHint!(first.Name)).GetAwaiter().GetResult();
            Require(archive.Reads == before && MtrDef.Pending(first.Name), "Worker touched the catalog");
            MtrFeed.Pump();
            Require(archive.Reads > before && !MtrDef.Pending(first.Name), "CX did not drain the worker hint");
            foreach (var (name, type) in materials)
            {
                var material = MtrDef.ResolveImmediate(name);
                Require(material != null && MtrDef.Bytes!(name)!.SequenceEqual(key.Read(name, type)!) &&
                    MdlParser.MaterialHint!(name) == material.RenderHint, $"Unresolved material {name}");
                int cached = archive.Reads;
                Require(ReferenceEquals(material, MtrDef.ResolveImmediate(name)) && cached == archive.Reads,
                    $"Material was read twice {name}");
            }
            Require(MtrDef.ResolveImmediate("cx_missing_mtr") == null && !MtrDef.Pending("cx_missing_mtr"),
                "Absent material should be a final answer");
            TexRegistry.CheckCatalogAccess();
            Console.WriteLine($"CX material feed armed, worker and cache passed. {MtrFeed.Stats()}");

            int generation = MtrFeed.Generation;
            var previous = MtrDef.Resolve(first.Name);
            DbFeed.ModuleEdge(log);
            Require(MtrFeed.Generation != generation && MtrDef.Pending(first.Name) && MtrDef.Pending("cx_missing_mtr"),
                "Old positive or negative material retained on module edge");
            MtrFeed.AcceptWorkerBytes(first.Name, key.Read(first.Name, first.Type), generation);
            Require(MtrDef.Pending(first.Name), "Late worker result survived the module edge");
            var current = MtrDef.ResolveImmediate(first.Name);
            Require(current != null && !ReferenceEquals(previous, current), "Material survived the module edge");
            Require(MtrDef.Reset(first.Name, out var waiting) && !waiting, "Valid override not re-read");
            var saved = MtrDef.Resolve(first.Name);
            archive.Fail = true;
            Require(!MtrDef.Reset(first.Name, out waiting) && waiting && saved != null &&
                ReferenceEquals(saved, MtrDef.Resolve(first.Name)), "Failed read discarded the active material");
            Console.WriteLine("CX module edge, stale completion and failed override retention passed.");
            Require(TexRegistry.ReadResourceBytes(first.Name, first.Type, out var failed) == null &&
                failed == "Catalog unavailable", "Lost catalog failure");
            int reads = archive.Reads;
            archive.Fail = false;
            Require(TexRegistry.ReadResourceBytes(first.Name, first.Type, out var held) == null &&
                held == failed && reads == archive.Reads, "Repeated catalog call after failure");
            try { TexRegistry.CheckCatalogAccess(); throw new InvalidOperationException("Host missed the error"); }
            catch (InvalidDataException error) when (error.InnerException is IOException { Message: "Catalog unavailable" }) { }
        }
        finally
        {
            try { DbFeed.ModuleEdge(log); }
            finally { TexRegistry.SessionSource = null; }
        }
        Require(TexRegistry.CatalogReader == null && ShaderResource.FreshLooseOverride == null &&
            TexRegistry.ResourceStandIn == null, "Catalog retained after release");
        TexRegistry.CheckCatalogAccess();
        TexRegistry.SessionSource = archive;
        try
        {
            LiveClient.AttachMaterialFeed(log);
            Require(MtrDef.Pending(first.Name) && MtrDef.ResolveImmediate(first.Name) != null,
                "CX did not load the next session");
            Require(TexRegistry.ReadResourceBytes(first.Name, first.Type, out var why) is { Length: > 0 } &&
                why == null, "Catalog did not recover");
            TexRegistry.CheckCatalogAccess();
        }
        finally
        {
            try { DbFeed.ModuleEdge(log); }
            finally { TexRegistry.SessionSource = null; }
        }
        Console.WriteLine("CX catalog failure, release and reattachment passed.");
    }
}
