using System.Collections.Concurrent;
using System.Numerics;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace NWNAnalog.AlloyHost;

internal sealed record DirectorObject(string Kind, string Id, object Data, object? Pose);
internal sealed record DirectorEvent(string Kind, string Id, object Data);
internal sealed record DirectorPacket(long TimeUs, int? GameMs, DirectorObject[] Objects, DirectorEvent[] Events);
internal sealed record DirectorEnd(string Reason, DirectorResource[] Resources, string[] Missing);

internal sealed class DirectorWriter
{
    private const string Format = "nwnanalog.director";
    private const int Version = 1;
    private readonly string _mode, _origin, _folder;
    private readonly BlockingCollection<DirectorPacket> _queue = new(12);
    private readonly string _visit;
    private DirectorEnd? _end;
    private volatile bool _failed;
    internal readonly string TakeId = Guid.NewGuid().ToString("N");
    internal readonly Task Completion;
    internal bool Failed => _failed;
    internal string? Failure { get; private set; }
    internal string Folder => _folder;

    internal DirectorWriter(string mode, string origin, string visit)
    {
        _mode = mode;
        _origin = origin;
        _visit = visit;
        var folder = Environment.GetEnvironmentVariable("NWNANALOG_DIRECTOR_OUTPUT");
        if (string.IsNullOrWhiteSpace(folder))
            folder = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NWNAnalog", "Director", "Takes");
        if (!Path.IsPathFullyQualified(folder)) throw new InvalidDataException("Expected an absolute Director output directory.");
        _folder = Path.Combine(folder, TakeId);
        Completion = Task.Run(Write);
    }

    internal bool Offer(DirectorPacket packet)
    {
        if (_failed || !_queue.TryAdd(packet)) { Abort("queue_overload"); return false; }
        return true;
    }

    internal void Finish(DirectorEnd end)
    {
        _end = end;
        _queue.CompleteAdding();
    }

    internal void Abort(string reason)
    {
        Failure ??= reason;
        _failed = true;
        _queue.CompleteAdding();
    }

    private sealed class Components<T>(Func<T, float[]> get) : JsonConverter<T> where T : struct
    {
        public override T Read(ref Utf8JsonReader r, Type t, JsonSerializerOptions o) => throw new NotSupportedException();
        public override void Write(Utf8JsonWriter w, T value, JsonSerializerOptions o)
        {
            w.WriteStartArray();
            foreach (float v in get(value)) w.WriteNumberValue(v);
            w.WriteEndArray();
        }
    }

    private static readonly JsonSerializerOptions Options = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        Converters = {
            new Components<Vector2>(v => [v.X, v.Y]),
            new Components<Vector3>(v => [v.X, v.Y, v.Z]),
            new Components<Vector4>(v => [v.X, v.Y, v.Z, v.W]),
            new Components<Quaternion>(q => { q = Quaternion.Normalize(q); return [q.X, q.Y, q.Z, q.W]; })
        }
    };

    private readonly Dictionary<string, int> _counts = new();
    private readonly HashSet<string> _channels = new();
    private readonly Dictionary<string, (string Kind, string Data, string? Pose)> _last = new();
    private readonly HashSet<string> _expired = [];
    private long _seq, _time;
    private int _samples;

    private string FileName(string name) => Path.Combine(_folder, name);
    private void Json(string name, object data)
    {
        using var stream = new FileStream(FileName(name), FileMode.CreateNew, FileAccess.Write, FileShare.None);
        JsonSerializer.Serialize(stream, data, Options);
        stream.Flush(true);
    }

    private void Emit(StreamWriter sink, string kind, string id, object data, int? gameMs)
    {
        sink.WriteLine(JsonSerializer.Serialize(new { t_us = _time, seq = ++_seq, kind, id, data, game_ms = gameMs }, Options));
        _counts[kind] = _counts.GetValueOrDefault(kind) + 1;
    }

    private void Accept(DirectorPacket frame, StreamWriter sink)
    {
        if (frame.TimeUs < _time || _samples == 0 && frame.TimeUs != 0 || _mode == "snapshot" && _samples != 0)
            throw new InvalidDataException("Invalid presentation clock.");
        _time = frame.TimeUs;
        bool first = _samples++ == 0;
        if (first)
            Json("initial.json", new { t_us = 0, last_seq = 0, game_ms = frame.GameMs, objects = frame.Objects });
        var present = new HashSet<string>(StringComparer.Ordinal);
        foreach (var obj in frame.Objects)
        {
            if (!present.Add(obj.Id) || _expired.Contains(obj.Id))
                throw new InvalidDataException("Duplicate or recycled lifetime.");
            _channels.Add(obj.Kind);
            string data = JsonSerializer.Serialize(obj.Data, Options);
            string? pose = obj.Pose == null ? null : JsonSerializer.Serialize(obj.Pose, Options);
            bool exists = _last.TryGetValue(obj.Id, out var previous);
            if (exists && previous.Kind != obj.Kind) throw new InvalidDataException("Lifetime changed kind.");
            if (!first)
            {
                if (!exists || previous.Data != data)
                    Emit(sink, obj.Kind + (exists ? ".update" : ".start"), obj.Id, obj.Data, frame.GameMs);
                if (obj.Pose != null && pose != previous.Pose)
                    Emit(sink, "pose", obj.Id, obj.Pose, frame.GameMs);
            }
            _last[obj.Id] = (obj.Kind, data, pose);
        }
        if (first && frame.Events.Length != 0) throw new InvalidDataException("Events precede initial state.");
        foreach (var e in frame.Events) Emit(sink, e.Kind, e.Id, e.Data, frame.GameMs);
        foreach (var id in _last.Keys.Where(id => !present.Contains(id)).ToArray())
        {
            Emit(sink, _last[id].Kind + ".stop", id, new { reason = "withdrawn" }, frame.GameMs);
            _expired.Add(id);
            _last.Remove(id);
        }
    }

    private void Write()
    {
        try
        {
            Directory.CreateDirectory(_folder);
            Json("manifest.json", new { format = Format, version = Version, complete = false, take_id = TakeId });
            using (var file = new FileStream(FileName("events.jsonl"), FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                using var sink = new StreamWriter(file, new System.Text.UTF8Encoding(false), 65536, true) { NewLine = "\n" };
                foreach (var packet in _queue.GetConsumingEnumerable())
                {
                    if (_failed) break;
                    Accept(packet, sink);
                }
                sink.Flush();
                file.Flush(true);
            }
            if (_failed || _samples == 0 || _end is not { } end) throw new InvalidDataException("Unfinished take.");
            var missing = new HashSet<string>(end.Missing);
            if (!Task.WhenAll(end.Resources.Select(r => r.Digest)).Wait(TimeSpan.FromSeconds(60)))
                throw new InvalidDataException("Unfinished resource reads.");
            var resources = end.Resources.Select(r => new {
                id = r.Id, resref = r.Resref, type = r.Type, storage_class = r.Storage,
                source = r.Storage switch { 0 => "unknown", 1 => "installed", _ => "override" },
                sha256 = r.Digest.Result, dependencies = r.Dependencies.Order().ToArray()
            }).ToArray();
            if (resources.Any(r => r.sha256 == null)) missing.Add("resource_bytes");
            Json("resources.json", new { resources });
            using var initial = JsonDocument.Parse(File.ReadAllBytes(FileName("initial.json")));
            using var catalog = JsonDocument.Parse(File.ReadAllBytes(FileName("resources.json")));
            if (initial.RootElement.GetProperty("objects").GetArrayLength() == 0 ||
                catalog.RootElement.GetProperty("resources").GetArrayLength() != resources.Length)
                throw new InvalidDataException("Empty scene or invalid catalog.");
            long seq = 0, time = 0;
            foreach (string row in File.ReadLines(FileName("events.jsonl")))
            {
                using var doc = JsonDocument.Parse(row);
                long t = doc.RootElement.GetProperty("t_us").GetInt64();
                if (t < time || t > _time || doc.RootElement.GetProperty("seq").GetInt64() != ++seq)
                    throw new InvalidDataException("Timeline check failed.");
                time = t;
            }
            if (seq != _seq) throw new InvalidDataException("Truncated event stream.");
            string[] files = ["initial.json", "events.jsonl", "resources.json"];
            var hashes = files.ToDictionary(x => x, x => {
                using var stream = File.OpenRead(FileName(x));
                return Convert.ToHexStringLower(SHA256.HashData(stream));
            });
            Json("manifest.ready", new {
                format = Format, version = Version, mode = _mode, take_id = TakeId, area_visit_id = _visit,
                build = typeof(DirectorWriter).Assembly.ManifestModule.ModuleVersionId.ToString("N"), source = _origin,
                duration_us = _time, last_seq = _seq, ended_by = end.Reason,
                basis = new { units = "nwn", up = "Z", axes = "NWN", origin = new[] { 0, 0, 0 }, quaternion = "xyzw" },
                clock = "presentation_delta_us", interpolation = "step", coverage = "client_disclosed", unobserved = "unknown",
                channels = _channels.Order().ToArray(), presented_updates = _samples, sample_counts = _counts,
                resource_count = resources.Length, missing_channels = missing.Order().ToArray(), dropped_intervals = Array.Empty<object>(),
                hashes, complete = true
            });
            File.Move(FileName("manifest.ready"), FileName("manifest.json"), true);
        }
        catch (Exception ex)
        {
            Failure ??= ex.GetType().Name;
            _failed = true;
            try { Json("incomplete.json", new { complete = false, reason = Failure, last_seq = _seq }); } catch { }
        }
    }
}
