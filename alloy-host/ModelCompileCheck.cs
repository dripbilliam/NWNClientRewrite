#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class ModelCompileCheck
{
    internal static void Installed(SessionCatalog source, ModelDef model)
    {
        int reads = source.ModelReads, refs = ModelCache.RefsOf(model), count = ModelCache.Resident;
        var directory = Directory.CreateTempSubdirectory("NWNAnalog-model-");
        try
        {
            string output = directory.FullName;
            string path = Path.Combine(output, model.Name + ".mdl");
            string result = ModelCompile.CompileSingle(model.Name + ".mdl", output, out bool compiled);
            if (!compiled || !File.Exists(path)) throw new InvalidDataException(result);
            var parsed = MdlParser.Parse(File.ReadAllBytes(path), model.Name, out string? why);
            if (parsed == null || parsed.FromAscii || parsed.Refusals != 0 || parsed.Nodes.Length != model.Nodes.Length)
                throw new InvalidDataException($"CX could not read its compiled model. {why}");
            ModelCompile.CompileSingle("", output, out bool accepted);
            if (accepted) throw new InvalidDataException("CX accepted a missing model name.");
            ModelCompile.CompileSingle(model.Name, path, out bool overwritten);
            if (overwritten || Directory.GetFiles(output).Length != 1)
                throw new InvalidDataException("CX accepted a file as a model output directory.");
            if (reads != source.ModelReads || refs != ModelCache.RefsOf(model) || count != ModelCache.Resident ||
                !ReferenceEquals(model, ModelCache.FindModel(model.Name)))
                throw new InvalidDataException("Compiling a placed model changed catalog or cache ownership.");
            Console.WriteLine($"CX compiled and reparsed {model.Name} nodes={parsed.Nodes.Length} refs={refs} with two refusals.");
            var names = source.ResourceNames(2002);
            var location = source.FileLocation(model.Name, 2002);
            if (!names.Contains(model.Name) || !names.Contains("auditfirst") || location.Kind != TexLoadRead.KindBif ||
                source.FileLocation("cx_absent_mdl", 2002).Kind != 0)
                throw new InvalidDataException("Missing model name, archive or unexpected resource.");
            Console.WriteLine($"Model catalog names={names.Count} located={model.Name} kind={location.Kind}");
            var visible = ResLocate.OfType(2002);
            bool fresh = ModelFeed.TryParseFresh(model.Name, false, out _, out _, out string? reason);
            Console.WriteLine($"CX model inputs visible={visible.Count} fresh={fresh} reason={reason} " +
                $"directory={ModelCompile.ResolveDir() != null} console={RustHost.ChatRunConsole("compilemodel")}");
        }
        finally { directory.Delete(recursive: true); }
    }
}
#endif
