using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

// Isolated process. Do not start HostShadows or register a second pass.
internal static class CasterStartupCheck
{
    internal static string Run(string key)
    {
        bool armed = false;
        var log = new ExtenderLog { Tap = line =>
        {
            if (line.Contains("CasterPass: armed --", StringComparison.Ordinal)) armed = true;
            Console.Error.WriteLine(line);
        }};
        // The standalone process has no executable hooks. SceneInputs never
        // dereferences this argument and CasterPass requires the original
        // primitive table before any use. Refuse to probe a game executable.
        if (Native.Sym(SymbolMap.PrimTypeTranslationTable) != IntPtr.Zero)
            throw new InvalidOperationException("This probe requires the standalone executable.");
        new SceneInputs().Initialize(log, null!);
        new CasterPass().Initialize(log, null!);
        try
        {
            var vk = AlloyRenderer.StartHost(log);
            using var world = new InstalledScene(key, "plc_x0_jar");
            TexRegistry.StartPreview(world);
            PresentTarget.Ensure(640, 360);
            for (int view = 0; view < 2; ++view)
            {
                AlloyRenderer.RecordPreview(vk, world, false, 0f);
                if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld)
                    throw new InvalidOperationException("Caster check lost its offscreen view.");
                FrameRegistry.Global.Run(FramePhase.PostPresent);
                log.Info($"CX caster input {view} module={GameGate.InModule} camera={FrameInputs.HasCamera} " +
                    $"focus={FrameInputs.HasFocus} records={AlloyRenderer.OrderCount} armed={armed}");
            }
            if (!armed || !FrameInputs.HasFocus || AlloyRenderer.OrderCount == 0)
                throw new InvalidOperationException("Stock caster service unavailable for the installed world.");
            return "CX caster startup accepted. Live area bake and retirement checks still required.";
        }
        finally { AlloyRenderer.ClosePreview(); }
    }
}
