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

    private static unsafe void CheckFastRegistration(ExtenderLog log)
    {
        using var hooks = new HookService(log);
        nint* entries = stackalloc nint[13];
        nuint* origs = stackalloc nuint[5];
        new Span<nuint>(origs, 5).Clear();
        if (NuiSolverInput.nwn_kiwi_inputs(entries, 13 * (nuint)sizeof(nint)) != 1 ||
            new ReadOnlySpan<nint>(entries, 13).ToArray().Where(p => p != 0).Distinct().Count() != 13)
            throw new InvalidDataException("Missing Kiwi methods or exception frames.");
        bool installed = RustHost.NuiFastSolverInit(hooks, 0, (nuint*)(entries + 8), origs);
        int originals = new ReadOnlySpan<nuint>(origs, 5).ToArray().Count(p => p != 0);
        Console.WriteLine($"CX solver fast trial boot={EnginePerfKnobs.Enabled.Boot} solve={NuiKnobs.Solve.V} installed={installed} originals={originals} active={RustHost.NuiFastSolverStatus().Active}");
        if (installed || originals != 0) throw new InvalidDataException("Review newly available fast registration.");
    }

    internal static void Start(ExtenderLog log, nint ctx)
    {
        if (NuiSolverInput.cxrs_nui_index_detach(ctx + 1) != 0 || RustHost.NuiSolverStatus().Off != 0)
            throw new InvalidDataException("Invalid solver registration.");
        if (EnginePerfKnobs.Enabled.Boot) CheckFastRegistration(log);
        try { NuiSolverInput.Attach(ctx, log); }
        catch (InvalidOperationException) { return; }
        throw new InvalidDataException("Accepted a duplicate native solver owner.");
    }

    internal void Check(ServerNuiBody body)
    {
        var index = RustHost.NuiSolverStatus();
        var fast = RustHost.NuiFastSolverStatus();
        Console.WriteLine($"CX solver boot={EnginePerfKnobs.Enabled.Boot} groups={body.LayoutGroups} calls={index.Calls} visited={index.Visited}/{index.Total} off={index.Off} active={fast.Active} constraints={fast.Constraints} suggests={fast.Suggests}");
        if (index.Off != 0 || index.Calls <= 0 || index.Total <= 0 || index.Visited >= index.Total ||
            RustHost.NuiSolverBroken || body.LayoutGroups < 4 || !NuiKnobs.Solve.V)
            throw new InvalidDataException("Missing CX indexed substitutions on the installed server window.");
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
            RustHost.NuiSolverStatus();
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
            Visit();
            if (body.LayoutGroups != before || !_boxes.TryGetValue("replaced", out var box) || box.W <= 0 ||
                _boxes["original"].W != box.W || fresh.Calls <= 0 || RustHost.NuiSolverBroken)
                throw new InvalidDataException("A group lost its layout across failure and recovery.");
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
            Console.WriteLine($"CX solver resize={original},{narrowed},{_boxes["check"].W} replaced=1 fresh={fresh.Calls} nested=restored");
        }
        finally
        {
            NuiKnobs.FitScreen.SetTransient(fit);
            body.InspectWidget = null;
        }
    }

    internal static void Released(nint ctx)
    {
        if (NuiSolverInput.cxrs_nui_index_detach(ctx) != 0 || RustHost.NuiSolverStatus().Off == 0)
            throw new InvalidDataException("Stale NUI index survived shutdown.");
    }
}
