using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal static void CheckStreaming(ExtenderLog log, bool reentry, Action present)
    {
        bool enabled = !reentry, previous = UiKnobs.Streaming.V;
        var before = UiHost.Windows.ToArray();
        var witness = new StreamingBarCheck(trial: true);
        try
        {
            if (!UiKnobs.Streaming.Enforce(enabled ? "1" : "0"))
                throw new InvalidDataException("CX refused the streaming policy.");
            var window = LiveClient.InstallStreamingBar(log);
            bool refused = false;
            try { LiveClient.InstallStreamingBar(log); }
            catch (InvalidOperationException) { refused = true; }
            if (!refused || UiHost.Windows.Count != before.Length + 1)
                throw new InvalidDataException("Duplicate streaming registration.");

            long deadline = Environment.TickCount64 + 20000;
            int paced = 0;
            do
            {
                present();
                witness.Observe(window);
                TexRegistry.CheckCatalogAccess();
                if (witness.enabled != enabled || !witness.admitted || witness.requested == 0)
                    throw new InvalidDataException("Missing CX streaming admission, policy or installed portraits.");
                // A warm catalog can drain before the native bar would show.
                // Space the first few test frames with outstanding portrait work
                // on both visits. CX still owns time, uploads and visibility.
                if (paced < 4 && witness.held > 0 && TexRegistry.InFlight > 0)
                {
                    ++paced;
                    System.Threading.Thread.Sleep(100);
                }
                if (Environment.TickCount64 > deadline)
                    throw new TimeoutException("Streaming did not settle. " + System.Text.Json.JsonSerializer.Serialize(witness));
            }
            while (witness.resident < 1024 || enabled && !witness.cleared);
            if (witness.textures == 0 || witness.held != 0 || witness.requested != witness.resident ||
                (witness.busyVertices > 0) != enabled || (witness.completeVertices > 0) != enabled)
                throw new InvalidDataException("Unexpected CX streaming submission. " + System.Text.Json.JsonSerializer.Serialize(witness));
        }
        finally
        {
            witness.Release();
            LiveClient.ReleaseStreamingBar();
            UiKnobs.Streaming.Release();
        }
        if (UiKnobs.Streaming.Enforced || UiKnobs.Streaming.V != previous || !UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("CX streaming owner or policy retained.");
        Console.WriteLine($"CX streaming enabled={enabled} textures={witness.textures} resident={witness.resident} " +
            $"held={witness.held} busy={witness.busyVertices} full={witness.completeVertices} cleared={witness.cleared} retired=clean");
    }
}
