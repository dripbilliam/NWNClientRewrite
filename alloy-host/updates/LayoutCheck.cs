using CX.Framework;

namespace NWNAnalog.Upgrade;

// Compare CX's real registered rows against the embedded release. Never provide an executable key.
internal static class LayoutCheck
{
    public static void Main(string[] args)
    {
        string scenario = args.Single();
        RustHost.Attach(new ExtenderLog());
        var tables = ClientBuilds.All;
        if (scenario is "missing" or "malformed" or "ambiguous")
        {
            bool validFixture = scenario switch {
                "missing" => tables.Count == 0,
                "malformed" => tables.Count == 1 && tables[0].Errors.Count != 0,
                _ => tables.Count == 2
            };
            if (!validFixture) throw new InvalidDataException($"Bad {scenario} fixture");
            try { _ = ClientBuilds.Offset("(abi)", "list.count"); }
            catch (TypeInitializationException e) when (e.GetBaseException() is InvalidDataException)
            {
                Console.WriteLine($"Rejected {scenario} layout");
                return;
            }
            throw new InvalidDataException($"Accepted {scenario} layout");
        }

        var table = tables.Single();
        // Declared walks a nested registry. Read the outer type before enumerating it.
        int missing = EngineLayout.MissingCount;
        var rows = EngineLayout.Declared.ToArray();
        if (table.Name != "8193.37-17" || table.Errors.Count != 0 || rows.Length != 1176)
            throw new InvalidDataException($"Unexpected table {table.Name}, errors {table.Errors.Count}, rows {rows.Length}, missing {missing}");
        if (ClientBuilds.Current != null || EngineLayout.KeyOk ||
            table.Rvas.Count == 0 || table.Rvas.Keys.Any(k => ClientBuilds.Rva(k) != 0) ||
            table.Lvas.Keys.Any(k => ClientBuilds.Lva(k) != 0))
            throw new InvalidDataException("An executable or address was selected");

        if (scenario == "original")
        {
            if (missing != rows.Length ||
                rows.Any(r => ClientBuilds.Offset(r.Class, r.Field) != default))
                throw new InvalidDataException("Original executable gate changed");
            Console.WriteLine($"Original gate rejected {rows.Length} records without a matching executable");
            return;
        }
        if (scenario != "valid" || missing != 0)
            throw new InvalidDataException("Incomplete layout");
        foreach (var r in rows)
        {
            var expected = table.Offsets[r.Class + "." + r.Field];
            if (expected.Windows != EngineLayout.RowValue(r.Class, r.Field) ||
                expected != ClientBuilds.Offset(r.Class, r.Field))
                throw new InvalidDataException($"Record mismatch at {r.Class}.{r.Field}");
        }
        Console.WriteLine($"Verified {rows.Length} records, no executable or addresses selected");
    }
}
