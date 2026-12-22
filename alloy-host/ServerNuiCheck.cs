using System.Text;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Nui;
using CX.Services.Radial;
using static NWNAnalog.AlloyHost.Nuklear;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [System.Runtime.InteropServices.UnmanagedCallersOnly]
    public static int CheckServerNui(byte* jui, byte* key, byte* child, byte* label)
    {
        try
        {
            if (_owner != 0 || _vk != null || Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OFFSCREEN_CHECK") != "1")
                throw new InvalidOperationException("Expected an isolated native UI test process.");
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            Program.ConfigureDirectories();
            NuiInputCheck.Run(Text(jui), Text(key), Text(child), Text(label));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

// Read-only observations for the one-player local fixture. The viewport sends
// normal input. No access to the action handlers or the outbound queue.
internal sealed class ServerNuiProbe
{
    private readonly Dictionary<string, object> _points = new();
    private bool _opened, _watched;
    internal void Begin() => _points.Clear();
    internal void Observe(string id, int row, Bounds b)
    {
        if (id is not ("check" or "row" or "next" or "third" or "original" or "replaced" or "toolbar_0")) return;
        if (b.W > 0 && b.H > 0)
            _points.TryAdd(id, new { x = b.X + b.W / 2, y = b.Y + b.H / 2, row });
    }

    internal void ReadBindings(IEnumerable<ServerNuiBody> windows)
    {
        foreach (var body in windows)
        {
            var root = body.Document;
            if (root.Id != "root") continue;
            var caption = root.ReadBinding("caption");
            if (caption.ValueKind != JsonValueKind.String) continue;
            var count = root.ReadBinding("count");
            _opened |= caption.ValueEquals("Native open event accepted") && count.ValueKind == JsonValueKind.Number &&
                count.TryGetInt32(out var rows) && rows == 2000;
            _watched |= caption.ValueEquals("Native watched bind accepted") && root.ReadBinding("echo_check").ValueKind == JsonValueKind.True;
        }
    }

    internal object Receipt()
    {
        bool hit = NuiHitTest.TryGet(out var h);
        return new { opened = _opened, watched = _watched, points = _points,
            hovered = hit ? Encoding.UTF8.GetString(h.Token()) : "", index = hit ? h.Row : -1 };
    }
}

internal static class ServerNuiCheck
{
    // Same type and resref lookup as the installed catalog. This isolated
    // module's override directory contains exactly the checked JUI input.
    private sealed class ModuleResource(string path) : IResourceSource
    {
        public byte[]? Read(string name, ushort type) =>
            type == 2083 && string.Equals(name, Path.GetFileNameWithoutExtension(path), StringComparison.Ordinal)
                ? File.ReadAllBytes(path) : throw new InvalidDataException("Unexpected module resource request.");
        public int StorageKind(string name, ushort type) => throw new InvalidOperationException("Unexpected storage probe.");
    }

    private static void CheckItemInput(ExtenderLog log)
    {
        // The same installed layered helm and palette rows as the inventory
        // check. Give the real CX lookup a server-form name with a cache suffix.
        const string key = "@item:2a?1";
        const uint item = 42u | ImageNames.ServerIdBit;
        RadialIcons.SetStandaloneItem(item, IconKind.Layered, 2, 2, true, ["ihelm_001"],
            [0,256,770,771,1028,1029,1286,1287,1536,1536]);
        try
        {
            while (!TexRegistry.TexturesReady()) Thread.Sleep(1);
            Span<byte> resref = stackalloc byte[RadialIcons.ResRefLen];
            resref.Clear();
            "ihelm_001"u8.CopyTo(resref);
            var frame = IconFrames.Read(resref, true);
            if (!ImageNames.TryItem(key, out uint id) || !RadialIcons.StandaloneItemCells(id | ImageNames.ServerIdBit,
                out int w, out int h) || w != 2 || h != 2 || !frame.Known)
                throw new InvalidOperationException("Missing installed NUI item data.");
            bool itemAccess = SymbolMap.Require(log, "NUI item access", SymbolMap.AppManager, SymbolMap.GetGameObject);
            bool load = SymbolMap.Require(log, "NUI image input", SymbolMap.NkLoadImg);
            bool get = SymbolMap.Require(log, "NUI image data", SymbolMap.ExoResManGet);
            bool capable = Capabilities.Collect("0").Any(p => p.Name == "cx_cap_itemicon");
            Console.WriteLine($"NUI item input cells={w}x{h} sheet={frame.Tw}x{frame.Th} crop={frame.Cw}x{frame.Ch} " +
                $"object={itemAccess} load={load} get={get} advertised={capable}");
        }
        finally { RadialIcons.RemoveStandaloneItem(item); }
        if (RadialIcons.StandaloneItemCells(item, out _, out _))
            throw new InvalidOperationException("A retired item retained an icon.");
    }

    internal static void Run(VkBackend vk, InstalledScene scene, ExtenderLog log, string jui, string input, string? installedLabel)
    {
        var frames = JsonSerializer.Deserialize<string[]>(File.ReadAllBytes(input))
            ?? throw new InvalidDataException("Missing server NUI frames.");
        var catalog = new ModuleResource(jui);
        using var session = new ServerNuiSession(log, id => id == 42 && installedLabel != null
            ? installedLabel : throw new InvalidOperationException("Unexpected TLK request."));
        void Receive(int frame) => session.Receive(Encoding.UTF8.GetBytes(frames[frame]));
        void Step(bool populated = true)
        {
            session.Update(catalog);
            session.QueueWindows(1280, 800);
            LiveArea.CheckNuiSubmission(vk, scene, session.Owner, populated);
        }
        void Event(string type, string element, int token, long serial, int row = -1)
        {
            var raw = session.Next() ?? throw new InvalidOperationException("Missing NUI " + type + " event.");
            using var document = JsonDocument.Parse(raw);
            var reply = document.RootElement;
            var events = reply.GetProperty("events");
            if (reply.GetProperty("token").GetInt32() != token || reply.GetProperty("serial").GetInt64() != serial ||
                events.GetArrayLength() != 1 || reply.GetProperty("binds").GetArrayLength() != 0 ||
                events[0].GetProperty("type").GetString() != type ||
                events[0].GetProperty("element").GetString() != element || events[0].GetProperty("index").GetInt32() != row)
                throw new InvalidOperationException("Wrong native NUI receipt. " + raw);
            Console.WriteLine($"NUI event {raw}");
        }
        Receive(0);
        session.Update(catalog);
        var first = session.Find(11) ?? throw new InvalidOperationException("The server child did not open.");
        long before = first.Document.Serial;
        Bounds button = default;
        first.InspectWidget = (id, _, b) => { if (id == "third") button = b; };
        Step();
        Event("open", "_window_", 11, before);
        int x = (int)(button.X + button.W / 2), y = (int)(button.Y + button.H / 2);
        if (button.W <= 0 || button.H <= 0 || !session.Covers(x, y) || session.Covers(1, 1))
            throw new InvalidOperationException("CX did not own the real native child's bounds.");
        session.Pointer(x, y, -2, false, 0);
        Step();
        if (!NuiHitTest.TryGet(out var hit) || hit.Row != -1 || !hit.Token().SequenceEqual("third"u8)
            || hit.Window != nk_window_find(session.Owner.Live.Context, "JsonWindow::child") || !hit.Contains(x, y))
            throw new InvalidOperationException("Real CX widget tracking lost the child's hovered button.");
        void Press(bool down)
        {
            if (!session.Pointer(x, y, Left, down, 0)) throw new InvalidOperationException("Lost server button hit.");
            Step();
        }
        Press(true);
        Step();
        Press(false);
        Event("click", "third", 11, before);
        if (session.Next() != null) throw new InvalidOperationException("Duplicated button event.");
        Receive(1);
        Step();
        var resource = session.Find(12) ?? throw new InvalidOperationException("The JUI window is missing.");
        Event("open", "_window_", 12, resource.Document.Serial);
        if (session.Resources != 1 || resource.Document.Id != "grandchild" || session.Count != 2)
            throw new InvalidOperationException("Incorrect live JUI resource admission.");
        // Leave a delivered action queued until replacement. Neither it nor a
        // delayed destroy from the old serial may affect the new document.
        Press(true);
        Press(false);
        // A second down arrives between the last draw and token reuse.
        session.Pointer(x, y, Left, true, 0);
        Receive(2);
        Receive(3);
        Receive(2);
        Step();
        var next = session.Find(11) ?? throw new InvalidOperationException("A stale destroy removed the new owner.");
        if (next.Document.Serial <= before || session.Count != 2) throw new InvalidOperationException("Window identity reused.");
        Event("open", "_window_", 11, next.Document.Serial);
        if (session.Next() != null) throw new InvalidOperationException("A stale click survived token reuse.");
        session.Pointer(x, y, Left, false, 0);
        Step();
        // Press and release between draws. A single click must survive.
        session.Pointer(x, y, Left, true, 0);
        session.Pointer(x, y, Left, false, 0);
        Step();
        Step();
        Event("click", "third", 11, next.Document.Serial);
        if (session.Next() != null) throw new InvalidOperationException("Duplicate rapid click.");
        session.QueueWindows(1280, 800, false);
        LiveArea.CheckNuiSubmission(vk, scene, session.Owner, false);
        if (session.Covers(x, y) || NuiHitTest.TryGet(out _)) throw new InvalidOperationException("A hidden window still has input.");
        Step();
        if (session.Next() != null || !session.Covers(x, y))
            throw new InvalidOperationException("Restoring the HUD sent a spurious event or left it inactive.");
        nk_window_close(session.Owner.Live.Context, "JsonWindow::grandchild");
        Step();
        Event("close", "_window_", 12, resource.Document.Serial);
        if (session.Count != 1 || session.Find(12) != null)
            throw new InvalidOperationException("A local close is still waiting for a server destroy.");
        Receive(4);
        Receive(5);
        Step(false);
        if (session.Count != 0 || session.Next() != null || session.Covers(x, y) || NuiHitTest.TryGet(out _) ||
            session.Owner.Queued != 0 || vk.Faults != 0)
            throw new InvalidOperationException("A retired NUI window retained input, output or queued work.");
        Console.WriteLine($"NUI input session received={session.Applied} jui={session.Resources} windows={session.Count} " +
            $"reuse={before}->{next.Document.Serial} stale=refused");
        if (installedLabel == null) return;
        if (!CX.Ui.UiHostService.StandaloneActive || CX.Services.Radial.RadialIcons.Standalone)
            throw new InvalidOperationException("Expected the native UI process with a fresh icon owner.");

        CX.Services.Radial.RadialIcons.BeginStandalone();
        try
        {
            CheckItemInput(log);
            Receive(6);
            Receive(7);
            session.Update(catalog);
            var root = session.Find(13) ?? throw new InvalidOperationException("Missing root window.");
            var seen = new HashSet<string>();
            int rows = 0;
            Bounds nextButton = default, check = default, firstRow = default;
            root.InspectWidget = (id, index, bounds) =>
            {
                seen.Add(id);
                if (id == "row" && index >= 0) ++rows;
                if (id == "next") nextButton = bounds;
                if (id == "check") check = bounds;
                if (id == "row" && index == 0) firstRow = bounds;
            };
            Step();
            Event("open", "_window_", 13, root.Document.Serial);
            using var range = JsonDocument.Parse(session.Next() ?? throw new InvalidOperationException("Missing server list range."));
            var item = range.RootElement.GetProperty("events")[0];
            if (item.GetProperty("type").GetString() != "range" || item.GetProperty("element").GetString() != "rows" ||
                item.GetProperty("payload").GetProperty("a").GetInt32() != 0 ||
                item.GetProperty("payload").GetProperty("z").GetInt32() != rows || rows is <= 0 or >= 2000)
                throw new InvalidOperationException("Invalid native server list range.");
            while (!TexRegistry.TexturesReady()) Thread.Sleep(1);
            rows = 0;
            Step();
            Console.WriteLine($"NUI input root rows={rows} drawing={root.DrawingKinds} owners={root.HeldImages} controls={seen.Count}");
            if (session.Next() != null || root.HeldImages != 1 || root.DrawingKinds != 255 || !seen.Contains("original")
                || !seen.Contains("edit") || !seen.Contains("chart") || nextButton.W <= 0 || nextButton.H <= 0)
                throw new InvalidOperationException("Missing authored widget body or duplicate event.");
            if (CX.Ui.TextRig.ResolveTid("is_light") == 0) throw new InvalidOperationException("Missing installed server artwork.");
            void Click(Bounds b, string id, int row = -1)
            {
                x = (int)(b.X + b.W / 2);
                y = (int)(b.Y + b.H / 2);
                session.Pointer(x, y, -2, false, 0);
                Step();
                if (!NuiHitTest.TryGet(out var actual) || !actual.Contains(x, y) || actual.Row != row ||
                    !actual.Token().SequenceEqual(Encoding.UTF8.GetBytes(id)))
                    throw new InvalidOperationException($"Expected {id}[{row}] at {x},{y}. CX reported {Encoding.UTF8.GetString(actual.Token())}[{actual.Row}].");
                Press(true);
                Press(false);
            }
            Click(check, "check");
            using var change = JsonDocument.Parse(session.Next() ?? throw new InvalidOperationException("Missing native change."));
            var bind = change.RootElement.GetProperty("binds")[0];
            if (change.RootElement.GetProperty("serial").GetInt64() != root.Document.Serial ||
                bind.GetProperty("bind").GetString() != "check" || !bind.GetProperty("value").GetBoolean() ||
                bind.GetProperty("index").GetInt32() != -1)
                throw new InvalidOperationException("Wrong checkbox binding.");
            Event("click", "check", 13, root.Document.Serial);
            Click(firstRow, "row", 0);
            Event("click", "row", 13, root.Document.Serial, 0);
            Click(nextButton, "next");
            Event("click", "next", 13, root.Document.Serial);
            int resident = CX.Ui.TextRig.ResolveSized("is_light", out int iw, out int ih);
            Console.WriteLine($"NUI stage before replacement tid={resident} {iw}x{ih}");
            Receive(8);
            seen.Clear();
            session.Update(catalog);
            if (root.HeldImages != 1 || CX.Ui.TextRig.ResolveTid("is_light") != resident)
                throw new InvalidOperationException("Lost server icon on a label-only update.");
            Step();
            if (!seen.Contains("replaced") || seen.Contains("original") || root.HeldImages != 1 ||
                CX.Ui.TextRig.ResolveSized("is_light", out int w, out int h) != resident || w != iw || h != ih)
                throw new InvalidOperationException("A label replacement invalidated unrelated native icon data.");
            Receive(9);
            session.Update(catalog);
            Step();
            var toolbar = session.Find(14) ?? throw new InvalidOperationException("Missing server toolbar.");
            Event("open", "_window_", 14, toolbar.Document.Serial);
            if (root.HeldImages != 1 || toolbar.HeldImages != 1 || !seen.Contains("replaced") || seen.Contains("original"))
                throw new InvalidOperationException("Server toolbar or replacement not applied.");
            Receive(10);
            Step();
            if (root.HeldImages != 1 || toolbar.HeldImages != 0 || CX.Ui.TextRig.ResolveTid("is_light") != resident)
                throw new InvalidOperationException("Closing the toolbar invalidated the root texture.");
            root.Document.Update("collapsed", JsonSerializer.SerializeToElement(true));
            Step();
            session.QueueWindows(1280, 800, false);
            LiveArea.CheckNuiSubmission(vk, scene, session.Owner, false);
            Step();
            if (nk_window_is_collapsed(session.Owner.Live.Context, "JsonWindow::root") == 0 || session.Next() != null)
                throw new InvalidOperationException("HUD suspension changed a server-disclosed collapse binding.");
            Receive(11);
            Step(false);
            if (session.Count != 0 || session.Next() != null || root.HeldImages != 0 || toolbar.HeldImages != 0 || vk.Faults != 0)
                throw new InvalidOperationException("A server window retained images or events.");
        }
        finally
        {
            session.ReleaseArea();
            CX.Services.Radial.RadialIcons.EndStandalone();
        }
    }
}
