using System.Numerics;
using System.Text.Json;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

// The accepted presentation is the only cut between initial state and events.
// Only this owner knows database handles and actual game identities.
internal sealed partial class DirectorFrame
{
    internal sealed record Voice(string Key, string Name, float[]? Position, double Offset, float Gain,
        float Pitch, bool Loop, float MaxDistance, float MinDistance);
    internal sealed record Facts(string? Tileset, int[]? Projectiles, Voice[]? Voices, Dictionary<uint, string>? Names);
    private readonly SessionCatalog _catalog;
    private readonly Dictionary<(string, string), string> _ids = [];
    private readonly HashSet<string> _missing = new(StringComparer.Ordinal);
    private readonly Dictionary<string, DirectorObject> _rows = [];
    private readonly List<DirectorEvent> _events = [];
    private int _serial;
    private int[]? _projectiles;
    private bool _closed;
    private double _elapsed;
    internal readonly DirectorWriter Writer;
    internal bool Snapshot { get; }
    internal int Width { get; private set; }
    internal int Height { get; private set; }
    internal string? Tileset { get; private set; }
    internal long TimeUs { get; private set; }
    internal bool First { get; private set; } = true;

    internal DirectorFrame(SessionCatalog catalog, string visit, bool snapshot, string source)
    {
        _catalog = catalog;
        Snapshot = snapshot;
        Writer = new DirectorWriter(snapshot ? "snapshot" : "take", source, visit);
        Missing("combat_results");
        Missing("joint_samples");
        Missing("voice_and_script_audio_outside_world_mixer");
        Missing("table_versions");
        Missing("sub_update_lifetimes");
    }

    internal string Id(string kind, DbId obj) => Id(kind, obj.Value.ToString(System.Globalization.CultureInfo.InvariantCulture));
    internal string Id(string kind, string key)
    {
        if (!_ids.TryGetValue((kind, key), out var id))
            _ids.Add((kind, key), id = kind + "-" + ++_serial);
        return id;
    }

    internal void Put(string kind, string id, object data, object? pose = null) =>
        _rows.Add(id, new DirectorObject(kind, id, data, pose));

    internal object Pose(Vector3 position, Quaternion rotation, float scale = 1f, string space = "world")
        => new { space, position, rotation, scale };

    internal bool Projectile(int serial) => _projectiles != null && Array.IndexOf(_projectiles, serial) >= 0;
    internal void Missing(string channel) => _missing.Add(channel);
    internal void Event(string kind, string id, object data)
    {
        if (_closed || First) return;
        if (_events.Count >= 4096) { Abort(); return; }
        _events.Add(new(kind, id, data));
    }

    internal void Abort()
    {
        if (_closed) return;
        _closed = true;
        Writer.Abort("observer_failed");
    }

    internal void Seal(string reason)
    {
        if (_closed) return;
        if (First) { Abort(); return; }
        _closed = true;
        if (_events.Count > 0) Missing("events_without_present");
        Writer.Finish(new(reason, _byId.Values.ToArray(), _missing.ToArray()));
    }

    internal void Capture(LiveArea area, int width, int height, double delta, int? gameMs, Facts input)
    {
        if (_closed || Writer.Failed || !double.IsFinite(delta) || delta < 0) throw new InvalidOperationException("Invalid capture state.");
        if (!First) _elapsed += delta;
        TimeUs = checked((long)Math.Round(_elapsed * 1000000d));
        (Width, Height, Tileset, _projectiles) = (width, height, input.Tileset, input.Projectiles);
        if (_projectiles == null) Missing("projectile_classification");
        _rows.Clear();
        _frameResources.Clear();
        _frameModels.Clear();
        area.CaptureDirectorArea(this);
        area.CaptureDirectorActors(this, input.Names);
        area.CaptureDirectorEffects(this);
        if (input.Voices == null) Missing("world_audio");
        else foreach (var voice in input.Voices)
        {
            string id = Id("sound", voice.Key);
            Put("sound", id, new { resource = Resource(voice.Name, 4), space = "world",
                position = voice.Position?.ToArray(), voice.Gain, voice.Pitch, voice.Loop,
                offset_us = checked((long)Math.Round(voice.Offset * 1000000)),
                attenuation = new { voice.MinDistance, voice.MaxDistance } });
        }
        foreach (var pair in _ids.Where(p => !_rows.ContainsKey(p.Value)).ToArray()) _ids.Remove(pair.Key);
        if (!Writer.Offer(new(TimeUs, gameMs, _rows.Values.ToArray(), _events.ToArray()))) throw new InvalidOperationException("Writer unavailable.");
        _events.Clear();
        First = false;
    }
}

internal sealed partial class LiveArea
{
    internal DirectorFrame? Director { get; private set; }
    private string? _directorVisit;
    private (int W, int H, double Delta, int? GameMs)? _directorBoundary;

    internal void BeginDirector(bool snapshot, string source)
    {
        if (Director != null || !Ready || _disposed) return;
        _directorVisit ??= Guid.NewGuid().ToString("N");
        Director = new(_resources, _directorVisit, snapshot, source);
        LiveClient.TrackDirector(Director.Writer);
    }

    internal void EndDirector(string reason)
    {
        var director = Director;
        Director = null;
        _directorBoundary = null;
        director?.Seal(reason);
    }

    internal bool DirectorPending => _directorBoundary.HasValue;

    internal void DirectorBoundary(int width, int height, double delta, int? gameMs)
    {
        if (Director == null) return;
        if (_directorBoundary != null)
        {
            Director.Abort();
            EndDirector("missing_input");
            return;
        }
        _directorBoundary = (width, height, delta, gameMs);
    }

    internal void SupplyDirector(string json)
    {
        if (Director is not { } f || _directorBoundary is not { } b) throw new InvalidOperationException("No pending presentation.");
        _directorBoundary = null;
        var facts = JsonSerializer.Deserialize<DirectorFrame.Facts>(json) ?? throw new InvalidDataException();
        f.Capture(this, b.W, b.H, b.Delta, b.GameMs, facts);
        if (f.Snapshot) EndDirector("snapshot");
    }
}
