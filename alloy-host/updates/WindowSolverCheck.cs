using CX.Framework;
using CX.Services.Nui;
using CX.Services.Perf;
using NWNAnalog.AlloyHost;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.Upgrade;

internal sealed class WindowSolverCheck
{
    private readonly Dictionary<string, Bounds> _boxes = [];

    internal void Observe(string id, int row, Bounds box)
    {
        if (row == -1 && id is "next" or "image_button" or "selected" or "check" or "caption" or "original" or "replaced" or "a" or "b" or "tall" or "after")
            _boxes[id] = box;
    }

    internal static unsafe void Start(ExtenderLog log, nint ctx)
    {
        NuiSolverInput.Require(ctx);
        using (var hooks = new HookService(log))
        {
            _ = (NuiKnobs.Enabled, NuiKnobs.Explain);
            bool registered = RustHost.NuiLayoutErrorsInit(hooks,
                (nuint)(delegate* unmanaged[Cdecl]<byte*, nuint, void>)&NuiSolverInput.Report);
            RustHost.NuiLayoutErrorsStatus(out bool broken, out long explained, out long missed);
            Console.WriteLine($"CX solver explanation original={registered} after={RustHost.NuiLayoutErrorsAfterOptimizePtr() != 0} explain={NuiKnobs.Explain.V} broken={broken} counts={explained},{missed}");
        }
        if (NuiSolverInput.cxrs_nui_index_detach(ctx + 1) != 0 || RustHost.NuiSolverStatus().Off != 0)
            throw new InvalidDataException("Invalid solver registration.");
        RequireTracked(ctx, 0);
        if (NuiSolverInput.cxrs_nui_group_detach(ctx + 1) != 0)
            throw new InvalidDataException("Foreign solver release succeeded.");
        try { NuiSolverInput.Attach(ctx, log); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Accepted a duplicate native solver owner.");
    }

    private static bool Fast => EnginePerfKnobs.Enabled.Boot;

    internal static void RequireTracked(nint ctx, int count)
    {
        nint tracked = NuiSolverInput.cxrs_nui_group_count(ctx);
        if (tracked != (Fast ? count : -1))
            throw new InvalidDataException($"Unexpected native solver count {tracked}, boot={Fast}, groups={count}.");
    }

    internal void Check(ServerNuiBody body)
    {
        var index = RustHost.NuiSolverStatus();
        var fast = RustHost.NuiFastSolverStatus();
        Console.WriteLine($"CX solver boot={EnginePerfKnobs.Enabled.Boot} groups={body.LayoutGroups} calls={index.Calls} visited={index.Visited}/{index.Total} off={index.Off} active={fast.Active} constraints={fast.Constraints} suggests={fast.Suggests}");
        RequireTracked(body.Document.Context, body.LayoutGroups);
        if (index.Off != 0 || RustHost.NuiSolverBroken || body.LayoutGroups < 4 || !NuiKnobs.Solve.V ||
            fast.Broken != 0 || fast.Fallbacks != 0 || (fast.Active != 0) != Fast ||
            (Fast ? fast.Constraints == 0 || fast.Suggests == 0 || index.Calls != 0
                  : index.Calls <= 0 || index.Total <= 0 || index.Visited >= index.Total || fast.Constraints != 0))
            throw new InvalidDataException("Unexpected native solver ownership on the installed server window.");
        var next = _boxes["next"];
        var image = _boxes["image_button"];
        var select = _boxes["selected"];
        var check = _boxes["check"];
        var caption = _boxes["caption"];
        Console.WriteLine($"CX solver native fixed={next.W},{image.W},{select.W} flexible={check.W} panel={caption.W}");
        if (next.W != 140 || image.W != 50 || select.W != 100 || check.W <= 0 || check.X < select.X + select.W ||
            caption.Y < next.Y + next.H || caption.W < check.X + check.W - next.X)
            throw new InvalidDataException("The installed controls did not consume their native Kiwi results.");
    }

    internal void Rebind(nint ctx, ServerNuiBody body, int width, int height, string replacement,
        Func<bool> draw, Action present)
    {
        bool fit = NuiKnobs.FitScreen.V;
        float original = _boxes["check"].W;
        using var packet = System.Text.Json.JsonDocument.Parse(replacement);
        var frame = packet.RootElement;
        var document = body.Document;
        if (frame.GetProperty("kind").GetString() != "nui-layout" ||
            frame.GetProperty("token").GetInt32() != document.Token ||
            frame.GetProperty("nativeSerial").GetInt64() != document.Serial)
            throw new InvalidDataException("Unexpected group replacement identity.");
        void Visit()
        {
            body.Update();
            if (!draw()) throw new InvalidDataException("The current group was not visible.");
            present();
        }
        try
        {
            NuiKnobs.FitScreen.SetTransient(false);
            var geometry = document.Layout.GetProperty("geometry");
            nk_window_set_bounds(ctx, "JsonWindow::root", new Bounds { W = width - 60, H = geometry.GetProperty("h").GetSingle() });
            Visit();
            float narrowed = _boxes["check"].W;
            int before = body.LayoutGroups;
            if (narrowed >= original || narrowed <= 0 || !_boxes.ContainsKey("original"))
                throw new InvalidDataException($"Missing resized group {original}/{narrowed} count={before}.");
            document.Replace(frame.GetProperty("element").GetString()!, frame.GetProperty("layout"));
            if (body.LayoutGroups != before - 1)
                throw new InvalidDataException("The withdrawn group's solver survived replacement.");
            RequireTracked(ctx, body.LayoutGroups);
            RustHost.NuiSolverStatus();
            RustHost.NuiFastSolverStatus();
            var failure = new InvalidDataException("Stop inside the newly bound widget.");
            body.InspectWidget = (id, index, box) =>
            {
                Observe(id, index, box);
                if (id == "replaced") throw failure;
            };
            try { Visit(); throw new InvalidDataException("Lost the failure in a nested server group."); }
            catch (InvalidDataException error) when (ReferenceEquals(error, failure)) { present(); }
            finally { body.InspectWidget = Observe; }
            var fresh = RustHost.NuiSolverStatus();
            var freshRust = RustHost.NuiFastSolverStatus();
            RequireTracked(ctx, body.LayoutGroups);
            _boxes.Remove("replaced");
            Visit();
            if (body.LayoutGroups != before || !_boxes.TryGetValue("replaced", out var box) || box.W <= 0 ||
                _boxes["original"].W != box.W || (Fast ? freshRust.Constraints == 0 || fresh.Calls != 0 : fresh.Calls <= 0) || RustHost.NuiSolverBroken)
                throw new InvalidDataException("A group lost its layout across failure and recovery.");
            void RedrawReplacement()
            {
                _boxes.Remove("replaced");
                Visit();
                if (body.LayoutGroups != before || !_boxes.TryGetValue("replaced", out var current) || current.W != box.W)
                    throw new InvalidDataException("A live server setting disrupted the group's native layout.");
            }
            // CX only changes ownership on a fresh group. A server hold must
            // leave existing Rust groups in place until withdrawal.
            RequireTracked(ctx, before);
            if (Fast && NuiSolverInput.cxrs_nui_group_detach(ctx) != 0)
                throw new InvalidDataException("Detached CX while the window still owned solvers.");
            if (NuiKnobs.Solve.Enforced || !NuiKnobs.Solve.Enforce("0"))
                throw new InvalidDataException("Failed to apply the server's layout setting.");
            try
            {
                document.Replace("replace", frame.GetProperty("layout"));
                RustHost.NuiSolverStatus();
                RustHost.NuiFastSolverStatus();
                RedrawReplacement();
                RequireTracked(ctx, before - 1);
                var held = RustHost.NuiSolverStatus();
                var retained = RustHost.NuiFastSolverStatus();
                if (NuiKnobs.Solve.V || held.Calls <= 0 || held.Total == 0 || held.Visited != held.Total ||
                    retained.Constraints != 0 || retained.Fallbacks != 0 || (Fast && retained.Suggests == 0) ||
                    retained.Broken == 0 || RustHost.NuiSolverBroken)
                    throw new InvalidDataException("CX did not keep existing groups during the server hold.");
            }
            finally { NuiKnobs.Solve.Release(); }
            RedrawReplacement();
            RequireTracked(ctx, before - 1);
            if (NuiKnobs.SolveCheck.V || NuiKnobs.SolveCheck.Enforced)
                throw new InvalidDataException("Expected layout comparison off on startup.");
            try
            {
                NuiKnobs.SolveCheck.SetTransient(true);
                document.Replace("replace", frame.GetProperty("layout"));
                RustHost.NuiFastSolverStatus();
                RustHost.NuiSolverStatus();
                RedrawReplacement();
                RequireTracked(ctx, before);
                var comparison = RustHost.NuiFastSolverStatus();
                var indexed = RustHost.NuiSolverStatus();
                if (comparison.Broken != 0 || comparison.Fallbacks != 0 ||
                    (Fast && comparison.Constraints == 0) || indexed.Calls <= 0 ||
                    indexed.Total == 0 || indexed.Total != indexed.Visited || RustHost.NuiSolverBroken)
                    throw new InvalidDataException("Missing layout comparison on installed replacement.");
            }
            finally { NuiKnobs.SolveCheck.SetTransient(false); }
            // The fresh comparison group already has a complete Kiwi tableau.
            // CX drops its Rust shadow without rebuilding the native group.
            RedrawReplacement();
            RequireTracked(ctx, before - 1);
            if (NuiKnobs.SolveCheck.V || NuiKnobs.SolveCheck.Enforced || RustHost.NuiFastSolverStatus().Broken != 0)
                throw new InvalidDataException("Layout comparison did not release.");
            document.Replace("replace", frame.GetProperty("layout"));
            RustHost.NuiFastSolverStatus();
            RustHost.NuiSolverStatus();
            RedrawReplacement();
            RequireTracked(ctx, before);
            var renewed = RustHost.NuiFastSolverStatus();
            var renewedIndex = RustHost.NuiSolverStatus();
            if (!NuiKnobs.Solve.V || NuiKnobs.Solve.Enforced || renewed.Broken != 0 || renewed.Fallbacks != 0 ||
                (Fast ? renewed.Constraints == 0 || renewedIndex.Calls != 0 : renewedIndex.Calls <= 0))
                throw new InvalidDataException("CX did not resume the selected solver on fresh admission.");
            Console.WriteLine($"CX solver policy retained=True released=True comparisonReleased=True boot={Fast} tracked={NuiSolverInput.cxrs_nui_group_count(ctx)}");
            // Supplemental geometry edge case inside the module's replaceable group.
            using var nested = System.Text.Json.JsonDocument.Parse("""
                {"type":"col","children":[
                  {"type":"col","children":[{"type":"label","id":"a"},{"type":"label","id":"b"}]},
                  {"type":"row","children":[{"type":"label","id":"tall","height":48}]},
                  {"type":"button","id":"after"}]}
                """);
            bool check = NuiKnobs.SolveCheck.V;
            try
            {
                NuiKnobs.SolveCheck.SetTransient(true);
                document.Replace("replace", nested.RootElement);
                RustHost.NuiSolverStatus();
                Visit();
                var checkedIndex = RustHost.NuiSolverStatus();
                var checkedRust = RustHost.NuiFastSolverStatus();
                RequireTracked(ctx, body.LayoutGroups);
                if (Fast && (checkedRust.Broken != 0 || checkedRust.Constraints == 0 || checkedRust.Suggests == 0 || checkedRust.Fallbacks != 0))
                    throw new InvalidDataException("Missing native Rust comparison.");
                var b = _boxes["b"];
                var tall = _boxes["tall"];
                if (b.Y < _boxes["a"].Y + _boxes["a"].H || tall.Y < b.Y + b.H ||
                    tall.H != 48 || _boxes["after"].Y < tall.Y + tall.H ||
                    checkedIndex.Calls <= 0 || checkedIndex.Visited != checkedIndex.Total || RustHost.NuiSolverBroken)
                    throw new InvalidDataException("Nested layout extents or CX's checked substitutions failed.");
                Console.WriteLine($"CX solver nested height={tall.H} ordered=True checked={checkedIndex.Total}");
            }
            finally
            {
                NuiKnobs.SolveCheck.SetTransient(check);
                document.Replace("replace", frame.GetProperty("layout"));
            }
            Visit();
            if (body.LayoutGroups != before) throw new InvalidDataException("Nested group replacement leaked a solver.");
            nk_window_set_bounds(ctx, "JsonWindow::root", new Bounds { W = width, H = height });
            Visit();
            if (_boxes["check"].W != original || _boxes["next"].W != 140)
                throw new InvalidDataException("The original panel width was not restored.");
            Console.WriteLine($"CX solver resize={original},{narrowed},{_boxes["check"].W} replaced=1 fresh={fresh.Calls} rust={freshRust.Constraints} nested=restored");
        }
        finally
        {
            NuiKnobs.FitScreen.SetTransient(fit);
            body.InspectWidget = null;
        }
    }

    internal static void Released(nint ctx)
    {
        if (NuiSolverInput.cxrs_nui_group_count(ctx) != -1 || RustHost.NuiFastSolverStatus().Active != 0 ||
            NuiSolverInput.cxrs_nui_group_detach(ctx) != 0 ||
            NuiSolverInput.cxrs_nui_index_detach(ctx) != 0 || RustHost.NuiSolverStatus().Off == 0)
            throw new InvalidDataException("Stale NUI index survived shutdown.");
    }
}
