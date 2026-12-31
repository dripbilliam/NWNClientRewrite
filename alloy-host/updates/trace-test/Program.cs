using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using NWNAnalog.AlloyHost;
using Mode = NWNAnalog.AlloyHost.WorkTrace.Mode;

internal static class Program
{
    private static string? _keep;

    public static int Main(string[] args)
    {
        CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
        bool measure = false;
        for (int i = 0; i < args.Length; i++)
        {
            if (args[i] == "--measure") measure = true;
            else if (args[i] == "--keep" && i + 1 < args.Length) _keep = Path.GetFullPath(args[++i]);
            else throw new ArgumentException("Usage: TraceTests [--measure] [--keep directory]");
        }

        Off();
        Counters();
        Filter();
        Worker();
        Partial();
        Hitch("quiet", 10, 1, 20, null);
        Hitch("hitch", 55, 1, 20, "50ms");
        Hitch("threshold", 24, 1, 20, "threshold");
        Hitch("double", 24, 1, 50, "double");
        Hitch("spike", 10, 80, 20, "call-spike");
        Overflow();
        AllocationAndCounts();
        Privacy();
        Hitch("op-spike", 10, 25, 20, "spike:actor.step");
        Console.Error.WriteLine("PASS WorkTrace off, counters, filtering, deferred attribution, lifetime reuse, partial close, hitch capture and overflow.");
        if (measure) Measure();
        return 0;
    }

    private static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
    }

    private static long Number(this JsonElement row, string key) => row.GetProperty(key).GetInt64();
    private static string? Text(this JsonElement row, string key) => row.GetProperty(key).GetString();
    private static IEnumerable<JsonElement> Events(this JsonElement frame) => frame.GetProperty("events").EnumerateArray();
    private static JsonElement Event(this JsonElement frame, string op) => frame.Events().Single(e => e.Text("op") == op);
    private static long Ticks(int ms) => Stopwatch.Frequency * ms / 1000;
    private static void Present(int n) => WorkTrace.Presented(n, Stopwatch.GetTimestamp(), -1);

    private static long Capture(string name, WorkTrace.Options options, Action emit,
        Action<JsonElement[]>? inspect = null, bool allowLoss = false)
    {
        string dir = _keep == null ? Path.Combine(AppContext.BaseDirectory, "trace-" + Guid.NewGuid().ToString("N"))
            : Path.Combine(_keep, name);
        Directory.CreateDirectory(dir);
        var before = Directory.GetFiles(dir, "work-*.jsonl").ToHashSet();
        try
        {
            WorkTrace.Configure(dir, options, generation: 17);
            try { emit(); }
            finally { WorkTrace.Stop(); }
            Check(!WorkTrace.Active && WorkTrace.CurrentId == 0, name + " did not stop");
            var files = Directory.GetFiles(dir, "work-*.jsonl").Where(p => !before.Contains(p)).ToArray();
            if (options.Mode == Mode.Off)
            {
                Check(files.Length == 0, "Disabled tracing opened a file");
                return 0;
            }
            string path = files.Single();
            var lines = File.ReadLines(path);
            var header = JsonSerializer.Deserialize<JsonElement>(lines.First());
            var footer = JsonSerializer.Deserialize<JsonElement>(lines.Last());
            Check(header.Text("kind") == "header" && header.Text("mode") == options.Mode.ToString().ToLowerInvariant()
                && header.Number("frequency") == Stopwatch.Frequency, name + " header");
            Check(footer.Text("kind") == "end" && !footer.GetProperty("truncated").GetBoolean(), name + " footer");
            long lost = footer.Number("lost");
            Check(allowLoss || lost == 0, $"{name} lost {lost} events");
            if (inspect != null)
            {
                var frames = lines.Skip(1).SkipLast(1).Select(s => JsonSerializer.Deserialize<JsonElement>(s)).ToArray();
                Check(frames.All(f => f.Text("kind") == "frame" && f.Number("generation") == 17),
                    name + " wrote a different generation");
                inspect(frames);
            }
            return lost;
        }
        finally
        {
            if (_keep == null)
            {
                foreach (string path in Directory.GetFiles(dir, "work-*.jsonl")) File.Delete(path);
                Directory.Delete(dir);
            }
        }
    }

    private static void Off() => Capture("off", new(Mode.Off), () =>
    {
        using (WorkTrace.Begin("actor.disabled", entity: 7))
        {
            Check(!WorkTrace.Active && WorkTrace.CurrentId == 0, "Disabled scope received an ID");
            WorkTrace.Event("resource.disabled");
        }
        Present(1);
    });

    // Deterministic budgets independent of clock readings or any running game.
    private static void AllocationAndCounts()
    {
        static void Submit(int actors)
        {
            for (int id = 0; id < actors; id++)
            {
                using var span = WorkTrace.Begin("actor.pose", entity: id, life: 3);
                WorkTrace.Event("effect.check", source: 7, sourceLife: 3, resource: "ice");
                for (int k = 0; k < 2; k++) CountRead("helm", "hit", 0, k);
            }
        }
        Submit(128);
        long before = GC.GetAllocatedBytesForCurrentThread();
        for (int i = 0; i < 32; i++) Submit(128);
        long disabled = GC.GetAllocatedBytesForCurrentThread() - before;
        Check(disabled == 0, $"Disabled recorder allocated {disabled} bytes");
        int[] levels = [0, 1, 2, 4, 8, 16, 32, 64, 128];
        long enabled = 0;
        Capture("counts", new(Mode.Counters), () =>
        {
            for (int i = 0; i < levels.Length; i++)
            {
                long start = GC.GetAllocatedBytesForCurrentThread();
                Submit(levels[i]);
                Present(i + 1);
                enabled += GC.GetAllocatedBytesForCurrentThread() - start;
            }
        }, frames =>
        {
            Check(frames.Length == levels.Length, "Missing count level");
            for (int i = 0; i < levels.Length; i++)
            {
                var rows = frames[i].Events().ToArray();
                Check(rows.Length == 3 * levels[i] && rows.Sum(r => r.Number("count")) == 4 * levels[i],
                    $"Unexpected work at {levels[i]} actors");
                Check(rows.Where(r => r.Text("op") == "resource.read").All(r =>
                    r.Number("life") == 3 && r.Number("count") == 2 && r.Text("resource") == "helm"), "Owner grouping");
            }
        });
        Console.Error.WriteLine($"PASS 0-128 actors, 1020 submitted units, 765 rows. Producer allocation: counters {enabled} B including seals, off {disabled} B for 16384 units.");
    }

    private static void Privacy() => Capture("privacy", new(Mode.Counters), () =>
    {
        WorkTrace.Event("fixture.resource", resource: "C:\\User Files\\private");
        WorkTrace.Event("fixture.resource", resource: "../private");
        WorkTrace.Event("fixture.resource", resource: "vdu_tex_ice");
        Present(1);
    }, frames =>
    {
        Check(!frames[0].ToString().Contains("private") && frames[0].ToString().Contains("vdu_tex_ice"),
            "Resource key filtering");
    });

    private static void CountRead(string key, string result, long size, int ordinal) =>
        WorkTrace.Event("resource.read", resource: key, result: result, bytes: size, value: ordinal);

    private static void Counters() => Capture("counters", new(Mode.Counters), () =>
    {
        using (WorkTrace.Begin("actor.create", entity: 7, life: 2, source: 3, sourceLife: 4))
        {
            CountRead("helm", "read", 20, 1);
            CountRead("helm", "read", 30, 2);
            CountRead("helm", "missing", 0, 3);
            CountRead("body", "read", 5, 4);
        }
        Present(1);
        CountRead("helm", "read", 10, 5);
        Present(2);
    }, frames =>
    {
        Check(frames.Length == 2 && frames[0].Events().Count() == 4, "Counter bucket boundaries");
        var row = frames[0].Events().Single(e => e.Text("resource") == "helm" && e.Text("result") == "read");
        Check(row.Number("count") == 2 && row.Number("bytes") == 50 && row.Number("value") == 2,
            "Counter reduction or last value");
        Check(row.Number("entity") == 7 && row.Number("life") == 2 && row.Number("source") == 3
            && row.Number("sourceLife") == 4 && row.Number("ticks") == 0 && row.Number("start") == 0,
            "Counter attribution or clock");
        Check(frames[1].Events().Single().Number("bytes") == 10, "Counters leaked across presentations");
    });

    private static void Filter() => Capture("filter", new(Mode.Entity, Entity: 7), () =>
    {
        WorkTrace.Event("unrelated", entity: 8);
        using (WorkTrace.Begin("actor.trigger", entity: 7, life: 2))
        using (WorkTrace.Begin("actor.reaction", entity: 12, life: 1))
            WorkTrace.Event("resource.request", resource: "cape");
        WorkTrace.Event("actor.linked", entity: 13, source: 7);
        WorkTrace.Event("unrelated", entity: 8, source: 12);
        Present(1);
    }, frames =>
    {
        var frame = frames.Single();
        Check(frame.Events().Count() == 4 && frame.Events().All(e => e.Text("op") != "unrelated"),
            "Entity filter leaked unrelated rows or omitted related rows");
        Check(frame.Event("actor.linked").Number("sourceLife") == 2, "Explicit source lifetime");
        Check(frame.Event("resource.request").Number("source") == 7, "Indirect selection lost the origin");
    });

    private static void Worker() => Capture("worker", new(Mode.Full), () =>
    {
        long token;
        using (WorkTrace.Begin("actor.attack", entity: 30, life: 3))
        using (WorkTrace.Begin("actor.react", entity: 40, life: 7))
            token = WorkTrace.CurrentId;
        Present(1);
        WorkTrace.Event("actor.rejoin", entity: 40, life: 8);
        Task.Run(() =>
        {
            Check(WorkTrace.CurrentId == 0, "Worker inherited an open stack");
            using (WorkTrace.Begin("resource.decode", parent: token, resource: "helm"))
                WorkTrace.Event("resource.received", bytes: 128, result: "read");
            Check(WorkTrace.CurrentId == 0, "Worker leaked a scope");
        }).GetAwaiter().GetResult();
        WorkTrace.Event("actor.current", entity: 40);
        Present(2);
    }, frames =>
    {
        Check(frames.Length == 2, "Worker presentation count");
        var root = frames[0].Event("actor.attack");
        var parent = frames[0].Event("actor.react");
        var worker = frames[1].Event("resource.decode");
        var leaf = frames[1].Event("resource.received");
        Check(worker.Number("thread") != parent.Number("thread") && worker.Number("parent") == parent.Number("id")
            && leaf.Number("parent") == worker.Number("id") && leaf.Number("root") == root.Number("id"),
            "Deferred worker ancestry or thread");
        Check(leaf.Number("entity") == 40 && leaf.Number("life") == 7 && leaf.Number("source") == 30
            && leaf.Number("sourceLife") == 3 && leaf.Number("bytes") == 128, "Worker identity or receipt");
        Check(frames[1].Event("actor.current").Number("life") == 8, "Old worker rolled back a reused ID");
    });

    private static void Partial() => Capture("partial", new(Mode.Timing), () =>
    {
        using var work = WorkTrace.Begin("actor.unpresented", entity: 22);
    }, frames =>
    {
        var frame = frames.Single();
        var row = frame.Event("actor.unpresented");
        Check(frame.Text("reason") == "partial" && row.Number("start") > 0 && row.Number("ticks") >= 0
            && row.Number("allocated") >= 0, "Unpresented timed work lost on shutdown");
    });

    private static void Hitch(string name, int duration, int calls, int threshold, string? reason) =>
        Capture(name, new(Mode.Hitch, Threshold: threshold), () =>
        {
            long tick = Stopwatch.GetTimestamp();
            for (int i = 1; i <= 14; i++)
            {
                for (int j = 0; j < (i == 13 ? calls : 1); j++) WorkTrace.Event("actor.step", entity: 7);
                tick += Ticks(i == 13 ? duration : 10);
                WorkTrace.Presented(i, tick, i * TimeSpan.TicksPerMillisecond);
            }
        }, frames =>
        {
            if (reason == null) { Check(frames.Length == 0, "Quiet hitch window was saved"); return; }
            Check(frames.Length == 14 && frames[0].Number("frame") == 1 && frames[^1].Number("frame") == 14,
                name + " hitch history or follow-up");
            Check(frames[12].Text("reason") == reason && frames[12].Events().Count() == calls
                && frames[12].GetProperty("cpuMs").GetDouble() == 1, name + " hitch trigger");
        });

    private static void Overflow()
    {
        const int offers = 10000;
        long expected = 0;
        long lost = Capture("overflow", new(Mode.Counters), () =>
        {
            for (int i = 0; i < offers; i++) WorkTrace.Event("resource.offer", entity: i);
            Present(1);
            WorkTrace.Event("resource.next");
            Present(2);
        }, frames =>
        {
            expected = offers - frames[0].Events().Count();
            Check(expected > 0 && expected < offers && frames[0].Number("lost") == expected, "Overflow accounting");
            Check(frames[1].Number("lost") == 0 && frames[1].Events().Single().Text("op") == "resource.next",
                "Overflow did not recover on the next frame");
        }, allowLoss: true);
        Check(expected == lost, "Overflow footer did not match the frame");
    }

    // Optional synthetic producer cost. Compare identical calls with tracing
    // disabled. Include frame sealing, exclude configuration and writer join.
    private static void Measure()
    {
        const int warm = 8, samples = 32;
        Console.WriteLine("entities,mode,samples,callsPerFrame,medianUs,p95Us,medianDeltaUsVsOff,medianAllocatedBytes,lost");
        foreach (int actors in new[] { 0, 1, 2, 4, 8, 16, 32, 64, 128 })
        {
            double baseline = 0;
            foreach (Mode mode in Enum.GetValues<Mode>())
            {
                var micros = new double[samples];
                var allocated = new long[samples];
                long lost = Capture($"measure-{mode.ToString().ToLowerInvariant()}-{actors}", new(mode, Entity: 1), () =>
                {
                    for (int i = 0; i < warm + samples; i++)
                    {
                        long bytes = GC.GetAllocatedBytesForCurrentThread();
                        long start = Stopwatch.GetTimestamp();
                        for (int actor = 1; actor <= actors; actor++)
                        {
                            using var scope = WorkTrace.Begin("actor.pose", entity: actor, life: 1);
                            WorkTrace.Event("actor.move");
                            CountRead("helm", "hit", 0, 1);
                            CountRead("helm", "hit", 0, 2);
                        }
                        Present(i + 1);
                        long end = Stopwatch.GetTimestamp();
                        if (i < warm) continue;
                        micros[i - warm] = (end - start) * 1e6 / Stopwatch.Frequency;
                        allocated[i - warm] = GC.GetAllocatedBytesForCurrentThread() - bytes;
                    }
                }, allowLoss: true);
                Array.Sort(micros);
                Array.Sort(allocated);
                double median = (micros[samples / 2 - 1] + micros[samples / 2]) / 2;
                if (mode == Mode.Off) baseline = median;
                double p95 = micros[(int)Math.Ceiling(samples * .95) - 1];
                long bytesMedian = (allocated[samples / 2 - 1] + allocated[samples / 2]) / 2;
                Console.WriteLine($"{actors},{mode},{samples},{actors * 4},{median:F3},{p95:F3},{median - baseline:F3},{bytesMedian},{lost}");
            }
        }
    }
}
