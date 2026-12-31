using System.Diagnostics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Threading.Channels;

namespace NWNAnalog.AlloyHost;

// Host diagnostics only. Never retain a Godot object, CX handle or network payload.
// A scope belongs to one thread. Pass its numeric id to a deferred consumer.
internal static class WorkTrace
{
    internal enum Mode { Off, Counters, Timing, Entity, Full, Hitch, Benchmark }
    internal readonly record struct Options(Mode Mode, long Entity = -1, int Threshold = 20);
    private static Session? _session;
    private static long _sequence;
    [ThreadStatic] private static Stack<Open>? _stack;
    private static Session? Current => Volatile.Read(ref _session);
    internal static bool Configured => Current != null;
    internal static bool Active => Current is { Failed: false };
    internal static bool Detailed => Current is { Failed: false } session && session.Settings.Mode != Mode.Benchmark;
    // OS thread IDs can be matched to independent CPU traces on Windows.
    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentThreadId();
    private static int ThreadId => OperatingSystem.IsWindows() ? (int)GetCurrentThreadId() : Environment.CurrentManagedThreadId;
    internal static long CurrentId => _stack != null && _stack.TryPeek(out var entry) &&
        entry.Session == Current ? entry.Id : 0;

    internal static void Configure(string directory, Options options, int generation)
    {
        if (Current is { } old && (options != old.Settings || generation != old.Generation)) Stop();
        if (options.Mode == Mode.Off || generation < 0 || Current != null) return;
        Volatile.Write(ref _session, new Session(directory, options, generation));
    }

    internal static void Stop()
    {
        var old = Interlocked.Exchange(ref _session, null);
        ClearStack();
        old?.Finish();
    }

    private static void ClearStack()
    {
        while (_stack != null && _stack.TryPop(out var item))
            if (item.Zone != 0) WorkTraceTracy.End(item.Zone);
    }

    internal static void Presented(long frame, long tick, long cpu)
    {
        if (Current is not { Failed: false } live) return;
        live.Seal(frame, tick, cpu, false);
        if (live.Settings.Mode != Mode.Counters && WorkTraceTracy.Enabled) WorkTraceTracy.Presented();
    }

    internal readonly struct Scope : IDisposable
    {
        internal readonly long Id;
        internal Scope(long id) => Id = id;
        public void Dispose() => End(Id);
    }

    private readonly record struct Link(long Id, long Root, long Entity, long Life, long Source,
        long SourceLife, bool Selected);
    private readonly record struct Open(Session Session, long Id, Link Link, long Parent, int Thread, long Start, long Zone,
        long Alloc, string Op, string? Resource, string Site, string? Result, long Bytes, long Count, double Value);

    internal static Scope Begin(string op, long entity = -1, long life = -1, long source = -1, long sourceLife = -1,
        string? resource = null, string? result = null, long bytes = 0, long count = 1, double value = 0, long parent = 0,
        [CallerFilePath] string file = "", [CallerLineNumber] int line = 0)
    {
        var session = Current;
        if (session == null || session.Failed) return default;
        if (session.Settings.Mode == Mode.Benchmark && !op.StartsWith("render.", StringComparison.Ordinal)) return default;
        var stack = _stack ??= new(16);
        if (stack.TryPeek(out var top) && top.Session != session) ClearStack();
        if (stack.Count >= 128) { session.Lose(); return default; }
        var prev = stack.TryPeek(out top) && (parent == 0 || parent == top.Id)
            ? top.Link : session.Find(parent);
        return session.OpenScope(stack, prev, parent, op, entity, life, source, sourceLife, resource, result,
            bytes, count, value, file, line);
    }

    internal static void Event(string op, long entity = -1, long life = -1, long source = -1, long sourceLife = -1,
        string? resource = null, string? result = null, long bytes = 0, long count = 1, double value = 0, long parent = 0,
        [CallerFilePath] string file = "", [CallerLineNumber] int line = 0)
    {
        if (!Active) return;
        if (Current?.Settings.Mode == Mode.Timing && !op.StartsWith("render.", StringComparison.Ordinal)) return;
        var scope = Begin(op, entity, life, source, sourceLife, resource, result, bytes, count, value, parent, file, line);
        End(scope.Id, instant: true);
    }

    internal static void End(long id, string? result = null, long bytes = 0, bool instant = false)
    {
        if (id == 0 || _stack == null) return;
        // Late completion after disable/area replacement cannot pop a newer span.
        if (!_stack.TryPeek(out var entry) || entry.Id != id)
        {
            if (entry.Session == Current) Current?.Lose();
            return;
        }
        _stack.Pop();
        if (entry.Zone != 0) WorkTraceTracy.End(entry.Zone);
        if (entry.Session == Current) entry.Session.Record(entry, result, bytes, instant);
    }

    private readonly record struct Row(long id, long parent, long root, int thread, long start, long ticks,
        long allocated, string op, long entity, long life, long source, long sourceLife, string? resource,
        string site, string? result, long bytes, long count, double value);
    private readonly record struct Bucket(string Op, int Thread, long Entity, long Life, long Source,
        long SourceLife, string? Resource, string Site, string? Result);
    private sealed record Frame(long frame, int generation, double ms, long tick, long tickEnd, int thread,
        double cpuMs, long allocated, double gcMs, int lost, string reason, Row[] events)
    {
        public string kind => "frame";
    }

    private sealed class Session
    {
        private const int MaxRows = 8192, MaxBuffered = 196608, History = 65536;
        internal readonly Options Settings;
        internal readonly int Generation;
        private readonly string _directory;
        private readonly string _name = $"work-{DateTime.UtcNow:yyyyMMdd-HHmmss}-{Environment.ProcessId}-{Guid.NewGuid():N}";
        private readonly object _gate = new();
        private readonly long _before = Volatile.Read(ref _sequence);
        private readonly Link[] _links = new Link[History];
        private readonly List<Row> _rows = new(1024);
        private readonly Dictionary<Bucket, int> _counters = new();
        private readonly Dictionary<(string, int), string> _sites = new();
        private readonly Dictionary<long, long> _lifetimes = new();
        private readonly Channel<Frame> _queue = Channel.CreateBounded<Frame>(new BoundedChannelOptions(384)
            { SingleReader = true, SingleWriter = true, AllowSynchronousContinuations = false });
        private readonly Queue<Frame> _ring = new();
        private readonly Task _writer;
        private int _lost, _frameLost, _buffered, _ringRows;
        private long _last, _lastFrame, _cpu = -1, _allocation, _pause, _tail, _cooldown;
        private double _mean, _workMean;
        private readonly Dictionary<string, int> _calls = new();
        private readonly Dictionary<string, double> _averages = new();
        private int _samples;
        private bool _closed;
        internal volatile bool Failed;
        internal Session(string directory, Options settings, int generation)
        {
            Settings = settings;
            Generation = generation;
            _directory = directory;
            _writer = Task.Run(Write);
            _last = Stopwatch.GetTimestamp();
            _allocation = GC.GetAllocatedBytesForCurrentThread();
            _pause = GC.GetTotalPauseDuration().Ticks;
        }

        internal void Lose(int count = 1)
        {
            Interlocked.Add(ref _lost, count);
            Interlocked.Add(ref _frameLost, count);
        }

        internal Link Find(long id)
        {
            if (id <= _before) return default;
            lock (_gate)
            {
                var link = _links[id % History];
                if (link.Id == id) return link;
                Lose();
                return default;
            }
        }

        internal Scope OpenScope(Stack<Open> stack, Link prev, long parent, string op, long entity,
            long life, long source, long sourceLife, string? resource, string? result,
            long bytes, long count, double value, string file, int line)
        {
            lock (_gate)
            {
                if (_closed || Failed) return default;
                // A late callback from a retired area cannot claim a new owner.
                if (parent > 0 && parent <= _before) { Lose(); return default; }
                bool publish = entity >= 0 && life >= 0 && parent == 0;
                if (prev.Id != 0)
                {
                    if (entity < 0) entity = prev.Entity;
                    if (life < 0 && entity == prev.Entity) life = prev.Life;
                    if (source < 0)
                    {
                        source = prev.Entity >= 0 && prev.Entity != entity ? prev.Entity : prev.Source;
                        sourceLife = source == prev.Entity ? prev.Life : prev.SourceLife;
                    }
                }
                if (entity >= 0)
                {
                    if (publish && (_lifetimes.Count < History || _lifetimes.ContainsKey(entity))) _lifetimes[entity] = life;
                    else if (life < 0) life = _lifetimes.GetValueOrDefault(entity, -1);
                }
                if (source >= 0 && sourceLife < 0) sourceLife = _lifetimes.GetValueOrDefault(source, -1);
                long id = Interlocked.Increment(ref _sequence);
                bool selected = Settings.Mode != Mode.Entity || prev.Selected ||
                    (Settings.Entity >= 0 && (entity == Settings.Entity || source == Settings.Entity));
                var link = new Link(id, prev.Id == 0 ? id : prev.Root, entity, life, source, sourceLife, selected);
                _links[id % History] = link;
                if (!_sites.TryGetValue((file, line), out var site))
                {
                    site = line > 0 ? $"{Path.GetFileName(file)}:{line}" : Limit(file);
                    if (_sites.Count < 4096) _sites[(file, line)] = site;
                }
                bool timed = Settings.Mode != Mode.Counters;
                stack.Push(new(this, id, link, prev.Id == 0 ? parent : prev.Id, ThreadId,
                    timed ? Stopwatch.GetTimestamp() : 0,
                    timed && selected && WorkTraceTracy.Enabled ? WorkTraceTracy.Begin(op, id, entity, source) : 0,
                    timed ? GC.GetAllocatedBytesForCurrentThread() : -1,
                    Limit(op), SafeResource(resource), site, result,
                    Math.Max(0, bytes), Math.Max(0, count), double.IsFinite(value) ? value : 0));
                return new Scope(id);
            }
        }

        private static string? SafeResource(string? name)
        {
            if (string.IsNullOrEmpty(name)) return null;
            if (name.Length > 128) return "[omitted]";
            foreach (char c in name)
                if (!char.IsAsciiLetterOrDigit(c) && !"_-:.@+#,".Contains(c)) return "[omitted]";
            return name;
        }

        private static string Limit(string text) => text.Length <= 128 ? text : text[..128];

        internal void Record(Open e, string? result, long bytes, bool instant)
        {
            if (!e.Link.Selected) return;
            var ticks = e.Start == 0 || instant ? 0 : Stopwatch.GetTimestamp() - e.Start;
            long allocation = e.Alloc < 0 ? -1 : instant ? 0 : GC.GetAllocatedBytesForCurrentThread() - e.Alloc;
            var c = e.Link;
            result ??= e.Result;
            if (result != null) result = Limit(result);
            bytes = bytes > 0 ? bytes : e.Bytes;
            lock (_gate)
            {
                if (_closed) return;
                bool counter = Settings.Mode == Mode.Counters;
                if (counter)
                {
                    var key = new Bucket(e.Op, e.Thread, c.Entity, c.Life, c.Source, c.SourceLife, e.Resource, e.Site, result);
                    if (_counters.TryGetValue(key, out int index))
                    {
                        var old = _rows[index];
                        _rows[index] = old with { count = old.count + e.Count, bytes = old.bytes + bytes, value = e.Value };
                        return;
                    }
                    if (_rows.Count < MaxRows) _counters.Add(key, _rows.Count);
                }
                if (_rows.Count >= MaxRows) { Lose(); return; }
                _rows.Add(new Row(e.Id, counter ? 0 : e.Parent, counter ? e.Id : c.Root, e.Thread, e.Start,
                    ticks, allocation, e.Op, c.Entity, c.Life, c.Source, c.SourceLife, e.Resource, e.Site,
                    result, bytes, e.Count, e.Value));
            }
        }

        private string Spike()
        {
            foreach (var row in _rows)
                _calls[row.op] = _calls.GetValueOrDefault(row.op) + 1;
            string spike = "";
            foreach (var (key, n) in _calls)
            {
                var mean = _averages.GetValueOrDefault(key);
                if (n > 16 && n > mean * 3 && _samples >= 10 && spike.Length == 0)
                    spike = "spike:" + key;
                if (_averages.Count < 2048 || _averages.ContainsKey(key))
                    _averages[key] = _samples <= 1 ? n : .95 * mean + .05 * n;
            }
            _calls.Clear();
            return spike;
        }

        internal void Seal(long frame, long now, long cpu, bool closing)
        {
            lock (_gate)
            {
                if (_closed) return;
                if (closing) _closed = true;
                var alloc = GC.GetAllocatedBytesForCurrentThread();
                var pauses = GC.GetTotalPauseDuration().Ticks;
                var ms = Math.Max(0, now - _last) * 1000.0 / Stopwatch.Frequency;
                string why = closing ? "partial" : _samples == 0 ? "warmup" : "";
                if (why == "" && Settings.Mode == Mode.Hitch)
                {
                    var spike = Spike();
                    if (ms >= Settings.Threshold) why = ms >= 50 ? "50ms" : ms >= 33 ? "33ms" : "threshold";
                    else if (_samples >= 10 && ms > _mean * 2) why = "double";
                    else if (_samples >= 10 && _rows.Count > Math.Max(64, _workMean * 2)) why = "call-spike";
                    else why = spike;
                }
                var sample = new Frame(frame, Generation, ms, _last, now, ThreadId,
                    cpu < 0 || _cpu < 0 ? -1 : (cpu - _cpu) / (double)TimeSpan.TicksPerMillisecond,
                    alloc - _allocation, (pauses - _pause) / (double)TimeSpan.TicksPerMillisecond,
                    Interlocked.Exchange(ref _frameLost, 0), why, _rows.ToArray());
                _lastFrame = frame;
                _last = now;
                _allocation = alloc;
                _pause = pauses;
                _cpu = cpu;
                _rows.Clear();
                _counters.Clear();
                if (closing || _samples++ > 0)
                {
                    _mean = _mean == 0 ? ms : _mean * .95 + ms * .05;
                    _workMean = _workMean == 0 ? sample.events.Length : _workMean * .95 + sample.events.Length * .05;
                }
                if (closing && sample.events.Length == 0 && sample.lost == 0) return;
                if (Settings.Mode != Mode.Hitch) { Enqueue(sample); return; }
                if (now <= _tail) { Enqueue(sample); return; }
                _ring.Enqueue(sample);
                _ringRows += sample.events.Length;
                while (_ring.Count > 1 && (now - _ring.Peek().tickEnd > 2 * Stopwatch.Frequency ||
                    _ringRows > MaxBuffered / 2 || _ring.Count > 300))
                    _ringRows -= _ring.Dequeue().events.Length;
                if (closing || why == "" || why == "warmup" || now < _cooldown) return;
                while (_ring.TryDequeue(out var item)) Enqueue(item);
                _ringRows = 0;
                _tail = now + 2 * Stopwatch.Frequency;
                _cooldown = _tail + Stopwatch.Frequency;
            }
        }

        private void Enqueue(Frame frame)
        {
            int n = frame.events.Length;
            if (Interlocked.Add(ref _buffered, n) <= MaxBuffered && _queue.Writer.TryWrite(frame)) return;
            Interlocked.Add(ref _buffered, -n);
            Lose(Math.Max(n, 1));
        }

        private async Task Write()
        {
            try
            {
                Directory.CreateDirectory(_directory);
                using var stream = new FileStream(Path.Combine(_directory, _name + ".jsonl"),
                    FileMode.CreateNew, FileAccess.Write, FileShare.Read, 65536, FileOptions.SequentialScan);
                void Line<T>(T obj)
                {
                    JsonSerializer.Serialize(stream, obj);
                    stream.WriteByte(10);
                }
                Line(new { kind = "header", version = 1, session = _name, mode = Settings.Mode.ToString().ToLowerInvariant(),
                    frequency = Stopwatch.Frequency, pid = Environment.ProcessId,
                    threadIds = OperatingSystem.IsWindows() ? "os" : "managed",
                    threshold = Settings.Threshold, selected = Settings.Entity, generation = Generation,
                    build = typeof(WorkTrace).Assembly.ManifestModule.ModuleVersionId.ToString() });
                stream.Flush();
                int batch = 0;
                await foreach (var frame in _queue.Reader.ReadAllAsync().ConfigureAwait(false))
                {
                    Interlocked.Add(ref _buffered, -frame.events.Length);
                    Line(frame);
                    if (++batch % 8 == 0 || frame.reason.Length != 0) stream.Flush();
                    if (stream.Position >= 512L << 20) { Failed = true; Lose(); break; }
                }
                Line(new { kind = "end", lost = Volatile.Read(ref _lost), truncated = Failed });
            }
            catch (Exception ex)
            {
                Failed = true;
                Console.Error.WriteLine($"Work trace stopped: {ex.Message}");
            }
        }

        internal void Finish()
        {
            Seal(_lastFrame + 1, Stopwatch.GetTimestamp(), -1, true);
            _queue.Writer.TryComplete();
            _writer.GetAwaiter().GetResult();
        }
    }
}
