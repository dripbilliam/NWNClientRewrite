using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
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
            MtrFeed.Attach(log);
            Console.WriteLine($"CX material gate with catalog={TexRegistry.CatalogReader != null} armed={MtrFeed.Armed}");

            archive.Fail = true;
            Require(TexRegistry.ReadResourceBytes(first.Name, first.Type, out var failed) == null &&
                failed == "Catalog unavailable", "Lost catalog failure");
            int reads = archive.Reads;
            archive.Fail = false;
            Require(TexRegistry.ReadResourceBytes(first.Name, first.Type, out var held) == null &&
                held == failed && reads == archive.Reads, "Repeated catalog call after failure");
            try { TexRegistry.CheckCatalogAccess(); throw new InvalidOperationException("Host missed the error"); }
            catch (InvalidDataException error) when (error.InnerException is IOException { Message: "Catalog unavailable" }) { }
        }
        finally { TexRegistry.SessionSource = null; }
        Require(TexRegistry.CatalogReader == null && ShaderResource.FreshLooseOverride == null &&
            TexRegistry.ResourceStandIn == null, "Catalog retained after release");
        TexRegistry.CheckCatalogAccess();
        TexRegistry.SessionSource = archive;
        try
        {
            Require(TexRegistry.ReadResourceBytes(first.Name, first.Type, out var why) is { Length: > 0 } &&
                why == null, "Catalog did not recover");
            TexRegistry.CheckCatalogAccess();
        }
        finally { TexRegistry.SessionSource = null; }
        Console.WriteLine("CX catalog failure, release and reattachment passed.");
    }
}
