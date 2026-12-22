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
        Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_FUNCTIONAL_CHECK") == "1" ? new() : null;
    internal object? StreamingBarEvidence => _streamCheck;
    internal void ObserveStreamingBar(Window window) => _streamCheck?.Observe(window);

    private sealed class StreamingBarCheck
    {
        public bool enabled { get; private set; }
        public bool admitted { get; private set; }
        public int textures { get; private set; }
        public int meshes { get; private set; }
        public int charts { get; private set; }
        public int busyVertices { get; private set; }
        public int completeVertices { get; private set; }
        public bool cleared { get; private set; }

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
