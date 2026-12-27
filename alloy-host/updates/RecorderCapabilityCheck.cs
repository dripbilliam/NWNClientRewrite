using CX.Alloy;
using CX.Framework;
using CX.Services.Hotkeys;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class RecorderCapabilityCheck
{
    internal static void Run(ExtenderLog log)
    {
        var recorder = new List<int>();
        var policy = new List<int>();
        bool refuse = false;
        void Property(string name, int value)
        {
            if (name == "cx_cap_policy") policy.Add(value);
            if (name != "cx_cap_nuirender") return;
            if (refuse) throw new IOException("Recorder output refused.");
            recorder.Add(value);
        }
        void Accept() => HotkeyHandshakeService.AcceptStandalone(Property, (_, _) => { });
        void Check(int[] draw, int[] windows, string step)
        {
            if (!recorder.SequenceEqual(draw) || !policy.SequenceEqual(windows))
                throw new InvalidDataException($"CX recorder {step} draw=[{string.Join(',', recorder)}] policy=[{string.Join(',', policy)}]");
            recorder.Clear();
            policy.Clear();
        }
        HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected UI event."));
        try
        {
            Accept();
            Check([], [], "unbound login");
            for (int i = 0; i < 2; ++i)
            {
                using var owner = NuklearContext.FromEmbeddedFont(log);
                owner.Bind();
                using var second = NuklearContext.FromEmbeddedFont(log);
                try { second.Bind(); throw new InvalidDataException("Accepted competing owner."); }
                catch (InvalidOperationException) { }
                Check([1], [1], "bound");
                if (i == 0)
                {
                    try
                    {
                        if (!Renderer.Gui.Enforce("0")) throw new InvalidDataException("GUI setting unavailable.");
                        Check([0], [1], "disabled GUI");
                    }
                    finally { Renderer.Gui.Release(); }
                    Check([1], [1], "restored GUI");
                    if (!HotkeyServerLinkService.ReceiveStandalone("P6Gnui.enabled=0"u8) || NuiKnobs.Enabled.V)
                        throw new InvalidDataException("Missing server NUI hold.");
                    Check([0], [1], "server disabled");
                    if (!HotkeyServerLinkService.ReceiveStandalone("P6Gnui.enabled="u8) || !NuiKnobs.Enabled.V)
                        throw new InvalidDataException("Missing server NUI release.");
                    Check([1], [1], "server restored");
                }
                nint context = owner.Live.Context;
                owner.Dispose();
                try { NuiFlush.UnbindStandalone(context); throw new InvalidDataException("Accepted stale owner."); }
                catch (InvalidOperationException) { }
                Check([0], [0], "released");
            }
            using (var failed = NuklearContext.FromEmbeddedFont(log))
            {
                refuse = true;
                try { failed.Bind(); throw new InvalidDataException("Ignored recorder callback failure."); }
                catch (IOException ex) when (ex.Message == "Recorder output refused.") { }
                finally { refuse = false; }
                if (NuiFlush.StandaloneLive || RustHost.NuiCxArmed || NuiFlush.OwnsStandalone(failed.Live.Context))
                    throw new InvalidDataException("Failed recorder announcement retained its owner.");
            }
            using (var retiring = NuklearContext.FromEmbeddedFont(log))
            {
                retiring.Bind();
                nint context = retiring.Live.Context;
                uint atlas = retiring.Atlas;
                refuse = true;
                try { retiring.Dispose(); throw new InvalidDataException("Ignored withdrawal failure."); }
                catch (IOException ex) when (ex.Message == "Recorder output refused.") { }
                finally { refuse = false; }
                if (NuiFlush.StandaloneLive || RustHost.NuiCxArmed || NuiFlush.OwnsStandalone(context) || VkTextures.Has(atlas))
                    throw new InvalidDataException("Failed recorder withdrawal leaked its context or font.");
            }
            HotkeyHandshakeService.StopStandalone();
            recorder.Clear();
            policy.Clear();
            using (var bound = NuklearContext.FromEmbeddedFont(log))
            {
                bound.Bind();
                Check([], [], "disconnected");
                Accept();
                Check([1], [1], "bound login");
                HotkeyHandshakeService.StopStandalone();
            }
            Check([], [], "disconnected release");
            Console.WriteLine("CX recorder policy=paired binds=2 settings=gui,nui callbacks=bind,release rejoin=bound disconnect=silent");
        }
        finally
        {
            try { HotkeyHandshakeService.StopStandalone(); }
            finally { HotkeyServerLinkService.StopStandalone(); }
        }
    }
}