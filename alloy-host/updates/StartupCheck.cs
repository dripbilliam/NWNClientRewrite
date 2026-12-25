using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using CX.Graphics.Rhi;

namespace NWNAnalog.Upgrade;

internal static class StartupCheck
{
    public static void Main(string[] args)
    {
        var log = new ExtenderLog();
;
        string profile = Directory.CreateTempSubdirectory("cx-vulkan-").FullName;
        string logs = Path.Combine(profile, "logs");
        if (!UserFolders.Settle(k => k == "LOGS" ? logs : null, profile, logs, log, ExtenderLog.MoveTo))
            throw new InvalidOperationException("Failed to isolate CX logs");
        Console.WriteLine($"CX boot logs in {logs}");
        RustHost.Attach(log);
        KnobGroup.Log = log;
        ShaderResource.Attach();
        if (args is ["--reject-unbound"])
        {
            try { RustHost.RequireStandaloneRecords(); }
            catch (InvalidDataException e) when (e.Message.StartsWith("Incomplete record layouts. Rust missing 1176,"))
            {
                Console.WriteLine(e.Message);
                return;
            }
            throw new InvalidDataException("The release library should have no standalone records.");
        }

        RustHost.RequireStandaloneRecords();
        Console.WriteLine("Standalone managed and native records available, no original executable selected.");
        if (args is ["--clock-only"])
        {
            FrameDelta.Resolve(log);
            ClockCheck.Run();
            return;
        }
        if (args is ["--gate-only"] or ["--gate-no-draw"] or ["--gate-stats"])
        {
            NWNAnalog.AlloyHost.WindowInputs.AttachClock();
            try
            {
                bool draw = args[0] != "--gate-no-draw";
                bool stats = args[0] == "--gate-stats";
                if (stats) Renderer.DrawHooks.Boot = DrawFunnelService.DrawModeStats;
                if (draw) SeamDraw.Install(log);
                if (AlloyGateInputs.HasWorldSource) throw new InvalidOperationException("Pass already attached");
                AlloyRenderer.DbArmPass(log);
                if (!AlloyGateInputs.HasWorldSource) throw new InvalidOperationException("Missing clock or world pass");
                AlloyGate.Arm(log);
                FrameRegistry.Global.Seal();
                FrameRegistry.Global.Run(FramePhase.Start);
                Console.WriteLine($"Gate={AlloyGate.Stand} mode={Renderer.DrawHooks.Boot} draw={DbFeed.Draw != null} pass={SeamDraw.Pass != null} clock={FrameDelta.Ready} reason={AlloyGate.Reason}");
                if (AlloyGate.Alloy || AlloyRenderer.ArmedForFrame || !FrameDelta.Ready ||
                    (DbFeed.Draw != null) != draw || SeamDraw.Pass == null || Renderer.DrawHooks.Boot !=
                    (stats ? DrawFunnelService.DrawModeStats : DrawFunnelService.DrawModeBatch))
                    throw new InvalidOperationException("Unexpected off-device gate state");
                var expected = stats ? AlloyStand.Choice : AlloyStand.Idle;
                if (AlloyGate.Stand != expected ||
                    !AlloyGate.Reason.Contains(stats ? "drawhooks" : draw ? "renderer never armed" : "scene draw", StringComparison.Ordinal))
                    throw new InvalidOperationException($"Unexpected gate verdict {AlloyGate.Stand}: {AlloyGate.Reason}");
                FrameRegistry.Global.Run(FramePhase.Start);
                if (AlloyGate.Stand != expected || FrameRegistry.Global.Names(FramePhase.Start).Count(n => n == "AlloyGate.verdict") != 1)
                    throw new InvalidOperationException("Gate changed unexpectedly or registered twice.");
                if (!new Checker(log).ExpectFlushed() || !ExtenderLog.TailHas("AlloyGate.SelfCheck: passed"))
                    throw new InvalidOperationException("AlloyGate self-check did not pass");
            }
            finally { NWNAnalog.AlloyHost.WindowInputs.DetachClock(); }
            if (AlloyGateInputs.HasWorldSource) throw new InvalidOperationException("Released clock still available");
            return;
        }
        RustHost.SelfCheck(log);
        EngineLayout.SelfCheck(log);
        using var hooks = new HookService(log);
        var owner = new AlloyRenderer();
        try
        {
            FrameDelta.Resolve(log);
            ClockCheck.Run();
            NWNAnalog.AlloyHost.WindowInputs.AttachClock();
            new FramePump().Initialize(log, hooks);
            SeamDraw.Install(log);
            owner.Initialize(log, hooks);
            new SceneInputs().Initialize(log, hooks);
            var frames = FrameRegistry.Global;
            frames.Seal();
            if (!frames.Sealed || SeamDraw.Pass == null || DbFeed.Draw == null ||
                frames.Names(FramePhase.Start).Count(n => n == "AlloyGate.verdict") != 1 ||
                frames.Names(FramePhase.PrePresent).Count(n => n == "SeamDraw.frame") != 1 ||
                frames.Names(FramePhase.PostPresent).Count(n => n == "AlloyRenderer.endFrame") != 1)
                throw new InvalidDataException("Missing or duplicate service registration");
            frames.Run(FramePhase.Start);
            int before = AlloyRenderer.FrameSeq;
            frames.Run(FramePhase.PostPresent);
            if (!FrameDelta.Ready || AlloyGate.Alloy || AlloyRenderer.FrameSeq != before)
                throw new InvalidDataException("Unbound original game started a frame");
            Console.WriteLine($"Gate={AlloyGate.Stand} clock={FrameDelta.Ready} pump={FramePump.Available} reason={AlloyGate.Reason}");
            Console.WriteLine($"Pre-present {string.Join(",", FrameRegistry.Global.Names(FramePhase.PrePresent))}");
            Console.WriteLine($"Armed={AlloyRenderer.ArmedForFrame} skinning={AlloyRenderer.Skinning} pass={SeamDraw.Pass != null} draw={DbFeed.Draw != null}");
            Console.WriteLine($"Post-present {string.Join(",", FrameRegistry.Global.Names(FramePhase.PostPresent))}");
            if (!new Checker(log).ExpectFlushed())
                throw new IOException("CX startup log did not flush");
            string[] lines = Directory.GetFiles(logs, "cx*.log").SelectMany(File.ReadLines).ToArray();
            foreach (var line in lines.Where(s => s.Contains("SelfCheck") || s.Contains("engine symbols unresolved")))
                Console.WriteLine(line);
            if (lines.Any(s => s.Contains("FAIL", StringComparison.Ordinal) && s.Contains("selfcheck", StringComparison.OrdinalIgnoreCase)))
                throw new InvalidDataException("CX reported a self-check failure");
            foreach (string suite in new[] { "FramePump", "ShadowMath", "RustHost", "TexStream", "RspShim", "Weather", "TexRegistry.UploadApprovedExamples", "TexRegistry" })
                if (!lines.Any(s => s.Contains(suite + ".SelfCheck: passed")))
                    throw new InvalidDataException($"No passing {suite} self-check");
            if (!lines.Any(s => s.Contains("AlloyRenderer: engine symbols unresolved")) || AlloyRenderer.ArmedForFrame)
                throw new InvalidOperationException("The expected executable gate was not observed");
        }
        finally
        {
            try { AlloyDevice.Forget(); }
            finally { NWNAnalog.AlloyHost.WindowInputs.DetachClock(); }
        }
    }
}
