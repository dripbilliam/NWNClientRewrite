using CX.Framework;
using CX.Services.Camera;
using CX.Services.Inventory;
using CX.Ui;
using System.Text.Json;

namespace NWNAnalog.Upgrade
{
    internal static unsafe class InventoryLifecycleCheck
    {
        private static void Search(InventoryWindow view)
        {
            for (int y = (int)view.Y; y < view.Y + view.H; y += 3)
                for (int x = (int)view.X; x < view.X + view.W; x += 3)
                {
                    if (view.HitTest(x, y).Kind != InvHitKind.Search) continue;
                    if (!UiHost.DispatchMouseButton(true, 1, x, y) ||
                        !InventoryService.StandaloneSearchFocused || !InventoryService.StandaloneKeyboard ||
                        !UiHost.AnyKeyboardOwner || !UiHost.HasPointerGrab)
                        throw new InvalidDataException("Search did not acquire the keyboard and pointer.");
                    fixed (byte* text = "cleric\0"u8)
                        if (!UiHost.DispatchText((nint)text) || view.Search != "cleric")
                            throw new InvalidDataException("CX search text was not delivered.");
                    return; // withdraw during this press
                }
            throw new InvalidDataException("No CX inventory search hit.");
        }

        internal static void Run(ExtenderLog log, HookService hooks)
        {
            using var players = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
            var data = players.RootElement.EnumerateArray().Single(p => p.TryGetProperty("trade", out _))
                .GetProperty("trade").GetProperty("inventory");
            using var strings = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
            var words = strings.RootElement.GetProperty("inventoryWords").Deserialize<Dictionary<uint, string>>()!;
            var previous = UiHost.Windows.ToArray();
            var frames = FrameRegistry.Global;
            var events = new List<string>();
            var menus = new List<(uint Id, int X, int Y, int Flags)>();
            var input = new InventoryInput
            {
                Word = id => words[id],
                Status = visible => events.Add(visible ? "open" : "close"),
                SelectPanel = page => events.Add($"page{page}"),
                Radial = (id, x, y, flags) => menus.Add((id, x, y, flags))
            };
            string prefix = InventoryKnobs.G.Name + ".";
            bool before = InventoryKnobs.Enabled.V;
            InventoryKnobs.Enabled.SetTransient(true);
            InventoryWindow? old = null;
            try
            {
                ServerPolicy.AllowKnobs(prefix);
                try
                {
                    try { InventoryService.InstallStandalone(log, hooks, input); throw new InvalidDataException("Took a busy policy."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("occupied")) { }
                    if (!RustHost.PolicyIsHoldable(prefix) || InventoryService.StandaloneInput != null)
                        throw new InvalidDataException("Failed startup disturbed the prior owner.");
                }
                finally { ServerPolicy.ForbidKnobs(prefix); }
                for (int visit = 0; visit < 3; ++visit)
                {
                    if (visit != 1) InventoryService.InstallStandalone(log, hooks, input);
                    if (visit == 0) frames.Seal();
                    try { InventoryService.InstallStandalone(log, hooks, input); throw new InvalidDataException("Duplicate inventory accepted."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("Duplicate")) { }
                    if (!previous.SequenceEqual(UiHost.Windows)) throw new InvalidDataException("Inventory active before player.");
                    input.PlayerId = data.GetProperty("player").GetUInt32();
                    input.BeginBackpack(input.PlayerId);
                    InventoryService.AttachStandalone(input);
                    try { InventoryService.AttachStandalone(input); throw new InvalidDataException("Duplicate view accepted."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("admission")) { }
                    var view = InventoryService.StandaloneWindow;
                    if (view == old || view.Open || view.Search != "" || view.Model.Count != 0 ||
                        UiHost.Windows.Count != previous.Length + 3 || !WindowSnap.HasSource(WindowSnap.Order.Inventory) ||
                        !RustHost.PolicyIsHoldable(prefix) || TargetFire.CurrentCover == null ||
                        !frames.Sealed || frames.Names(FramePhase.Start).Count(n => n == "Inventory.models") != 1 ||
                        InventoryNative.PlayerId() != input.PlayerId || !TextRig.InventoryHasFaces())
                        throw new InvalidDataException("Inventory registration or fresh player state is incomplete.");
                    events.Clear();
                    InventoryService.SetStandaloneVisible(true, true);
                    if (!view.Open || !events.SequenceEqual(new[] { "open", "page1", "page0" }) ||
                        view.Model.Awaiting != 0 || !InventoryService.SnapRectOut(out _))
                        throw new InvalidDataException($"Unexpected inventory open: {string.Join(',', events)}.");
                    int seq = InventoryNative.BagSeq;
                    InventoryBackpackCheck.Populate(input, data, out _);
                    InventoryNative.Fill(view.Model);
                    if (view.Model.Count != 2 || view.Model.Equipped.Count(x => x.Oid != InventoryModel.Invalid) != 7 ||
                        !InventoryNative.BagArrived(0, seq) || InventoryNative.EquipSeq != 1)
                        throw new InvalidDataException("Service did not read the admitted CX repository.");
                    InventoryService.SetStandaloneVisible(true, false);
                    InventoryService.SetStandaloneVisible(true, true);
                    if (view.Open || events.Count != 4 || events[^1] != "close")
                        throw new InvalidDataException("Server show or player toggle did not use CX visibility.");
                    InventoryService.SetStandaloneVisible(true, false);
                    view.Layout(Metrics.Scale * InventoryKnobs.Size.V, InventoryKnobs.Mode.V == InventoryKnobs.ModeScrolled,
                        InventoryKnobs.Search.V, 1280, 800);
                    InventoryNative.Fill(view.Model);
                    var player = UiHost.Windows.Single(w => !previous.Contains(w) && w.StandsFor == GuiPanel.Inventory);
                    var targets = InventoryWindowCheck.Targets(view, input, player);
                    if (view.Act?.Method.Name != "OnAction") throw new InvalidDataException("Missing service policy route.");
                    menus.Clear();
                    foreach (var (id, pos) in targets)
                    {
                        if (!UiHost.DispatchMouseButton(true, 3, pos.X, pos.Y) || !UiHost.HasPointerGrab ||
                            !UiHost.DispatchMouseButton(false, 3, pos.X, pos.Y) || UiHost.HasPointerGrab)
                            throw new InvalidDataException($"Service did not receive the click on {id}.");
                    }
                    if (menus.Count != 0) throw new InvalidDataException("Unexpected original game item callbacks.");
                    Console.WriteLine($"CX inventory action hits={targets.Count} radial={menus.Count}");
                    Search(view);
                    int count = events.Count;
                    if (visit == 0) InventoryService.ResetStandalone();
                    else InventoryService.ReleaseStandalone();
                    input.EndBackpack();
                    old = view;
                    frames.Run(FramePhase.Start);
                    if (view.Open || events.Count != count || view.Act != null || UiHost.HasPointerGrab || UiHost.AnyKeyboardOwner ||
                        !previous.SequenceEqual(UiHost.Windows) || WindowSnap.HasSource(WindowSnap.Order.Inventory) ||
                        RustHost.PolicyIsHoldable(prefix) || TargetFire.CurrentCover != null || TextRig.InventoryHasFaces())
                        throw new InvalidDataException("Inventory retained resources or sent on release.");
                    try { InventoryService.SetStandaloneVisible(true, true); throw new InvalidDataException("Retired inventory opened."); }
                    catch (InvalidOperationException e) when (e.Message.Contains("retired")) { }
                }
                Console.WriteLine("CX inventory lifecycle owners=3 windows=3 callbacks=1 status=matched pages=1,0 repository=9 search=clean grab=clean released=clean");
            }
            finally
            {
                InventoryService.ReleaseStandalone();
                input.EndBackpack();
                InventoryKnobs.Enabled.SetTransient(before);
            }
        }
    }
}

namespace CX.Ui
{
    public static unsafe partial class TextRig
    {
        internal static bool InventoryHasFaces()
        {
            lock (_bakeLock)
                return _early.Any(f => f.Owner is "inventory" or "inventory.gold") ||
                    _holders.Values.Any(v => v.Contains("inventory") || v.Contains("inventory.gold"));
        }
    }
}