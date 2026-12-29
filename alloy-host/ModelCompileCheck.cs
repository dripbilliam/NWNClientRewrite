#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class ModelCompileCheck
{
    internal static void FreshBatch(SessionCatalog source, ulong bodyHash)
    {
        if (!ModelFeed.TryParseFresh("auditbody", true, out var body, out _, out string? why) ||
            body == null || body.ContentHash != bodyHash || !body.FromAscii)
            throw new InvalidDataException($"CX missed the selected loose alias. {why}");
        if (source.HasFixture("plc_x0_jar", 2002)) return;
        // Compile only the small replacement catalog created by the test.
        var names = ResLocate.OfType(2002);
        if (names.Count is 0 or > 64 || names.Any(n => !n.StartsWith("audit", StringComparison.Ordinal)))
            throw new InvalidDataException("Unexpected batch input outside the isolated catalog.");
        var directory = Directory.CreateTempSubdirectory("NWNAnalog-batch-");
        try
        {
            foreach (bool ascii in new[] { true, false })
            {
                string output = Path.Combine(directory.FullName, ascii ? "ascii" : "all");
                string summary = ModelCompile.CompileAllVisible(ascii, output, false, out bool ok);
                if (!ok || !File.Exists(Path.Combine(output, "auditfirst.mdl")) ||
                    !File.Exists(Path.Combine(output, "auditbase.mdl")) || File.Exists(Path.Combine(output, "auditbad.mdl")) ||
                    ModelCache.Resident != 0 || !ReferenceEquals(ModelCache.Source, source))
                    throw new InvalidDataException($"CX batch compilation failed. {summary}");
            }
            Console.WriteLine($"CX compiled both visible selections from {names.Count} resources with an empty cache.");
        }
        finally { directory.Delete(recursive: true); }
    }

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
            if (!visible.SequenceEqual(names)) throw new InvalidDataException("CX received a different model catalog.");
            if (!ModelFeed.TryParseFresh(model.Name, false, out var fresh, out _, out string? reason) ||
                fresh == null || fresh.ContentHash != model.ContentHash || ReferenceEquals(fresh, model))
                throw new InvalidDataException($"CX could not read the original placed model outside the cache. {reason}");
            if (ModelFeed.TryParseFresh(model.Name, true, out _, out bool skipped, out _) || !skipped ||
                ModelFeed.TryParseFresh("cx_absent_mdl", false, out _, out _, out _))
                throw new InvalidDataException("CX did not distinguish binary and missing resources.");
            var ascii = Path.Combine(output, "ascii");
            var loaded = Path.Combine(output, "loaded");
            ModelCompile.CompileLoaded(true, ascii);
            ModelCompile.CompileLoaded(false, loaded);
            if (File.Exists(Path.Combine(ascii, model.Name + ".mdl")) ||
                !File.Exists(Path.Combine(loaded, model.Name + ".mdl")) ||
                !File.Exists(Path.Combine(ascii, "auditbase.mdl")) ||
                reads != source.ModelReads || refs != ModelCache.RefsOf(model) || count != ModelCache.Resident)
                throw new InvalidDataException("Wrong CX compiled selection or ownership.");
            Console.WriteLine($"CX model inputs visible={visible.Count} fresh={fresh.Nodes.Length} binarySkipped={skipped}");
            var log = new ExtenderLog();
            var data = Path.Combine(output, "data");
            Program.ConfigureDirectories(dataRoot: data);
            UserFolders.Removal?.Join();
            using var hooks = new HookService(log);
            ModelCompile.Attach(log);
            ModelCompile.Install(log, hooks);
            string alias = Path.Combine(data, "modelcompiler");
            if (EngineLink.AliasPath("MODELCOMPILER") != alias) throw new InvalidDataException("Wrong profile alias.");
            using (var binding = new ModelCompilerBinding())
            {
                string reply = ModelCompile.CompileSingle(model.Name, null, out bool wrote);
                string resultFile = Path.Combine(alias, model.Name + ".mdl");
                if (!wrote || !File.Exists(resultFile) || !File.ReadAllBytes(path).SequenceEqual(File.ReadAllBytes(resultFile)))
                    throw new InvalidDataException($"CX default compiler output mismatch. {reply}");
                if (RustHost.ChatRunConsole("compilemodel"))
                    throw new InvalidDataException("A compiler reply was routed without an active chat area.");
            }
            if (ModelCompile.ResolveDir() != null)
                throw new InvalidDataException("CX retained the standalone compiler output directory.");
            Console.WriteLine("CX compiler used the profile alias, refused an absent chat receiver and released the directory.");
        }
        finally { directory.Delete(recursive: true); }
    }
}
#endif
