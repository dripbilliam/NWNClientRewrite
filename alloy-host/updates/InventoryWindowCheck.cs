using System.Text.Json;
using CX.Services.Inventory;
using CX.Ui;

namespace NWNAnalog.Upgrade;

// Prove CX window routing separately from InventoryService.Initialize, whose
// original hook requirement is checked independently in InventoryEquipmentCheck.
internal static class InventoryWindowCheck
{
    internal static Dictionary<uint,(int X,int Y)> Targets(InventoryWindow view, InventoryInput input, Window window)
    {
        var targets = new Dictionary<uint,(int X,int Y)>();
        for (int y = (int)view.Y; y < view.Y + view.H; y += 4)
            for (int x = (int)view.X; x < view.X + view.W; x += 4)
            {
                if (!view.TryGetHoveredItem(x, y, out uint id, out _, out _, out _, out _)) continue;
                if (targets.ContainsKey(id) || UiHost.HitTest(x, y) != window) continue;
                targets.Add(id, (x,y));
            }
        if (targets.Count != input.Items.Count || !input.Items.Keys.All(targets.ContainsKey))
            throw new InvalidDataException($"CX window covered {targets.Count} of {input.Items.Count} items.");
        return targets;
    }

    internal static void Run(InventoryInput input)
    {
        using var file = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
        var words = file.RootElement.GetProperty("inventoryWords").Deserialize<Dictionary<uint,string>>()!;
        var requests = new List<InvAction>();
        var view = new InventoryWindow { Word = id => words[id], Act = requests.Add };
        var previous = UiHost.Windows.ToArray();
        if (UiHost.HasPointerGrab || words.Count != 13)
            throw new InvalidDataException("Dirty inventory test or missing installed TLK words.");
        var window = InventoryService.NewWindow(view);
        try
        {
            view.Show();
            view.Layout(Metrics.Scale * InventoryKnobs.Size.V, InventoryKnobs.Mode.V == InventoryKnobs.ModeScrolled,
                InventoryKnobs.Search.V, 1280, 800);
            input.Fill(view.Model);
            // A detached CX view has no window bindings. Exercise the actual
            // client codes here before checking the admitted player's view.
            var codes = file.RootElement.GetProperty("inventoryKeys").Deserialize<int[]>()!;
            if (codes.Length != 22 || codes.Any(k => k <= 0) || codes.Distinct().Count() != codes.Length)
                throw new InvalidDataException("Incomplete inventory window codes.");
            for (int i = 0; i < 6; ++i)
                if (UiHost.DispatchKey((uint)codes[i], NWNAnalog.AlloyHost.WindowFieldKeys.Modifiers(false, i == 5, false)) ||
                    view.SearchFocused || view.Page != 0 || !view.Open || requests.Count != 0)
                    throw new InvalidDataException($"Unexpected unbound inventory key {codes[i]}.");
            Console.WriteLine("CX inventory detached clientKeys=22 unbound=6");
            var targets = Targets(view, input, window);
            foreach (var (id, pos) in targets)
            {
                int n = requests.Count;
                if (!UiHost.DispatchMouseButton(true, 3, pos.X, pos.Y) || !UiHost.HasPointerGrab ||
                    !UiHost.DispatchMouseButton(false, 3, pos.X, pos.Y) || UiHost.HasPointerGrab ||
                    requests.Count != n + 1 || requests[n].Kind != InvActKind.Radial || requests[n].Oid != id)
                    throw new InvalidDataException($"Wrong CX inventory request for {id}.");
            }
            var first = targets.Values.First();
            view.Hide();
            if (UiHost.HitTest(first.X, first.Y) == window || UiHost.DispatchMouseButton(true, 3, first.X, first.Y))
                throw new InvalidDataException("Hidden inventory intercepted input.");
            view.Show();
            if (!UiHost.DispatchMouseButton(true, 3, first.X, first.Y) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("Reopened inventory lost the pointer.");
        }
        finally
        {
            view.Hide();
            UiHost.Unregister(window);
        }
        if (UiHost.HasPointerGrab || !previous.SequenceEqual(UiHost.Windows))
            throw new InvalidDataException("CX inventory retained a window or a grab.");
        Console.WriteLine($"CX inventory window items={input.Items.Count} words={words.Count} right=matched hidden=clear reopen=clean grab=released");
    }
}