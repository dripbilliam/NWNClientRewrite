using System.Reflection;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Perf;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // The real bar can draw and disappear between two scripted visit checks.
    // Keep only this area's observations and only in an isolated functional run.
    private readonly StreamingBarCheck? _streamCheck =
        Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1"
            ? new(UsesTrialPortraits()) : null;

    private static bool UsesTrialPortraits() =>
        Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_DM_CHECK") == "1" ||
        (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_CHAT_CHECK") == "1" &&
         !string.IsNullOrEmpty(Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_CHAT_DESKTOP")) &&
         Environment.GetEnvironmentVariable("NWNANALOG_STREAM_TRIAL") is "on" or "off");

    internal object? StreamingBarEvidence => _streamCheck;
    internal void ObserveStreamingBar(Window window) => _streamCheck?.Observe(window);

    private sealed class StreamingBarCheck(bool trial)
    {
        public bool enabled { get; private set; }
        public bool admitted { get; private set; }
        public int textures { get; private set; }
        public int meshes { get; private set; }
        public int charts { get; private set; }
        public int busyVertices { get; private set; }
        public int completeVertices { get; private set; }
        public bool cleared { get; private set; }

        public int requested { get; private set; }
        public int resident { get; private set; }
        public int held => _images.Count;
        private string[]? _names;
        private readonly List<TexId> _images = new();

        // Only isolated functional trials supply these installed portrait resrefs.
        // Keep a bounded set of real jobs. CX still controls all clocks, worker
        // scheduling, uploads, the decision to show the bar and its draw.
        private void Portraits()
        {
            if (!trial) return;
            if (_names == null)
            {
                var names = Environment.GetEnvironmentVariable("NWNANALOG_STREAM_PORTRAITS");
                if (string.IsNullOrEmpty(names)) return;
                _names = names.Split(',');
                if (_names.Length > 1024 || _names.Any(n => n.Length > 16 || !n.StartsWith("po_", StringComparison.Ordinal)))
                    throw new InvalidDataException("Invalid streaming trial portrait list.");
            }
            for (int i = _images.Count - 1; i >= 0; --i)
            {
                var id = _images[i];
                if (!TexRegistry.Valid(id) || TexRegistry.Final(id))
                    throw new InvalidDataException($"Streaming trial lost {TexRegistry.ResrefOf(id)}.");
                if (!TexRegistry.Resident(id)) continue;
                TexRegistry.Release(id);
                _images.RemoveAt(i);
                ++resident;
            }
            while (_images.Count < 128 && requested < _names.Length)
            {
                var id = TexRegistry.Acquire(_names[requested], TexKind.Plain, priority: false);
                if (id.IsNull) throw new InvalidDataException($"No slot for {_names[requested]}.");
                _images.Add(id);
                ++requested;
                TexRegistry.CheckCatalogAccess();
            }
        }

        internal void Release()
        {
            foreach (var image in _images) TexRegistry.Release(image);
            _images.Clear();
        }

        // Read the actual baked batch after submission. UiHost may coalesce
        // adjacent text draws. A layer or command count alone is ambiguous.
        private static FieldInfo Field(string name) => typeof(StreamingBarService)
            .GetField(name, BindingFlags.Static | BindingFlags.NonPublic) ??
            throw new InvalidOperationException($"Missing CX streaming observation {name}.");
        private readonly FieldInfo _batch = Field("_b"), _tex = Field("_bakedTex"),
            _geo = Field("_bakedGeo"), _charts = Field("_bakedCharts");

        internal void Observe(Window window)
        {
            if (!UiHost.Windows.Contains(window) || window.DrawContent?.Method.DeclaringType != typeof(StreamingBarService))
                throw new InvalidOperationException("Streaming window lost its CX owner.");
            enabled = UiKnobs.Streaming.V;
            if (!GameGate.InGame) return;
            admitted = true;
            textures = Math.Max(textures, TexRegistry.InFlight);
            Portraits();
            meshes = Math.Max(meshes, DbFeed.Retrying);
            charts = Math.Max(charts, MeshChart.InFlight);
            ReadOnlySpan<float> batch = ((VertexBatch)_batch.GetValue(null)!).AsSpan();
            if (batch.IsEmpty) return;
            var layer = UiHostService.Windows(window.DrawBand);
            for (int i = 0; i < layer.CmdN; ++i)
            {
                ref readonly var cmd = ref layer.Cmds[i];
                if (cmd.Kind != UiDrawKind.Text || cmd.Count * VertexBatch.Floats < batch.Length) continue;
                var range = layer.Verts.AsSpan(cmd.First * VertexBatch.Floats, cmd.Count * VertexBatch.Floats);
                if (range.IndexOf(batch) < 0) continue;
                int vertices = batch.Length / VertexBatch.Floats;
                if ((int)_tex.GetValue(null)! + (int)_geo.GetValue(null)! + (int)_charts.GetValue(null)! > 0)
                    busyVertices = vertices;
                else if (busyVertices > 0)
                    completeVertices = vertices;
                return;
            }
            if (completeVertices > 0) cleared = true;
        }
    }
}
