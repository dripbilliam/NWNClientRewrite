using CX.Alloy;
using CX.Alloy.Db;
using static CX.Alloy.TexLoadRead;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static void CheckTextureFiles(SessionCatalog source)
    {
        using var handles = new Handles();
        void Check(string name, ushort type, byte kind)
        {
            var loc = source.FileLocation(name, type);
            var original = source.Read(name, type);
            if (loc.Kind != kind || loc.ResType != type || original == null ||
                !handles.Read(loc, out var bytes, out _) || !bytes.SequenceEqual(original))
                throw new InvalidDataException($"CX could not read {name}:{type} through its native location.");
        }
        Check("auditrgb", 3, KindLoose);
        Check("auditrgb", 2033, KindErf);
        Check("auditpixel", 2022, KindLoose);
        if (!source.FileLocation("auditnone", 2033).IsNull)
            throw new InvalidDataException("Missing file yielded an archive location.");
        Console.WriteLine("CX native session locations verified for loose TGA, HAK DDS, TXI and absence.");
    }
}
