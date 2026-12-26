using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Services.Quickbar;
using CX.Services.Spellbook;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Spellbook
{
    internal sealed class SpellDropCheck
    {
        internal int X, Y, Slot = -1, Picks;
        internal readonly List<(int Slot, long Packed, bool Sla)> Requests = [];

        internal int Pick(int x, int y)
        {
            ++Picks;
            return x == X && y == Y ? Slot : -1;
        }

        internal bool Assign(int slot, long packed, bool sla)
        {
            Requests.Add((slot, packed, sla));
            return true;
        }
    }

    public sealed partial class SpellbookService
    {
        internal static void CheckDrop(SpellDropCheck bar, bool reentry)
        {
            var input = WindowInput;
            var (x, y, spell) = _s.Book.CheckLeafHit(self: true);
            int sx = bar.X, sy = bar.Y;
            if (UiHost.HitTest(x, y) != _s.BookWin || UiHost.HitTest(sx, sy) != null ||
                !input.Focused || input.Modal || input.NuiCovered || QuickbarService.CxShowing)
                throw new InvalidDataException("No accessible stock quickbar drop.");
            input.MouseX = x;
            input.MouseY = y;
            if (!UiHost.DispatchMouseButton(true, 1, x, y) || !UiHost.HasPointerGrab)
                throw new InvalidDataException("The installed spell did not acquire the pointer.");
            input.MouseX = sx;
            input.MouseY = sy;
            UiHost.DispatchMouseMotion(sx, sy);
            if (!UiHost.DispatchMouseButton(false, 1, sx, sy) || UiHost.HasPointerGrab)
                throw new InvalidDataException("Spell drag did not release the pointer.");
            int resolved = QuickbarNative.SlotAtScreen(sx, sy);
            Console.WriteLine($"CX spell drop control reentry={reentry} spell={spell} stock={bar.Slot} resolved={resolved} picks={bar.Picks} requests={bar.Requests.Count}");
            if (resolved != -1 || bar.Picks != 0 || bar.Requests.Count != 0)
                throw new InvalidDataException("The original quickbar already accepts standalone input.");
        }
    }
}

namespace NWNAnalog.AlloyHost
{
    internal sealed partial class LiveArea
    {
        // Build the stock strip from its installed models. Query the same CX scene and
        // use the exact same picker and bottom-origin pixel convention as QuickbarPick.
        internal static unsafe void CheckSpellDrop(SeamRegistry registry, SpellDropCheck bar, bool reentry)
        {
            if (!GuiPass.Screen(out int width, out int height)) throw new InvalidDataException("No GUI viewport.");
            var (scene, camera) = MapScene("pnl_quick_bar");
            var slots = Enumerable.Range(0, QuickbarLayout.Slots).Select(_ => new QuickControl()).ToArray();
            DbId panel = default;
            try
            {
                var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
                    .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
                DbId Create(string model)
                {
                    fixed (byte* p = System.Text.Encoding.UTF8.GetBytes(model + "\0"))
                    {
                        var id = Facade.ObjectId(create((nint)p, 0, 0));
                        if (!SceneDb.Objects.Valid(id)) throw new InvalidDataException($"Missing quickbar model {model}.");
                        SceneDb.ObjFlags[id.Index] |= ObjFlag.Gui;
                        return id;
                    }
                }

                DbCamera.SetPosition(camera, new(0, 0, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
                var r = QuickbarService.ScreenRect(width, height, 1, QuickbarKnobs.Enabled.V, QuickbarKnobs.Alignment);
                DbCamera.SetViewPort(camera, r.X, 0, r.W, r.H);
                panel = Create("pnl_quick_bar");
                ObjectSlots.JoinScene(panel, Facade.ObjectShell(panel), scene, SceneDb.SceneFacade[scene.Index]);
                DbAnim.ComposeFor(panel);
                for (int i = 0; i < slots.Length; i++)
                {
                    int part = DbAnim.PartByName(panel, $"slot{i + 1:00}");
                    if (part < 0) throw new InvalidDataException("Missing installed quickbar hook.");
                    var button = slots[i].Button = Create(QuickModel(i));
                    ObjectSlots.AttachAt(button, Facade.ObjectShell(button), panel, part, ObjectSlots.Mode(0));
                    DbAnim.ComposeFor(button);
                    DbAnim.GetAnimation(button, "up", out _, out float length);
                    if (DbAnim.PlayAnimation(button, "up", 0, RunFlags.NoReuse | RunFlags.NoFadeIn, length) == 0)
                        throw new InvalidDataException("No installed quickbar button pose.");
                    DbAnim.AnimateObject(button, 0);
                }
                int page = reentry ? 2 : 0;
                int y = height - (int)(r.H * .5f);
                for (int x = 4; x < width; x += 8)
                {
                    if (UiHost.HitTest(x, y) != null) continue;
                    int slot = PickQuickbar(scene, camera, panel, slots, page, x, height - y);
                    if (slot < 0) continue;
                    (bar.X, bar.Y, bar.Slot) = (x, y, slot);
                    SpellbookService.CheckDrop(bar, reentry);
                    return;
                }
                throw new InvalidDataException($"No exposed installed quickbar slot at {width}x{height} y={y} panel={r}.");
            }
            finally
            {
                bar.Slot = -1;
                foreach (var control in slots)
                    if (SceneDb.Objects.Valid(control.Button)) ObjectSlots.DestroyRecord(control.Button);
                if (SceneDb.Objects.Valid(panel)) ObjectSlots.DestroyRecord(panel);
                DestroySceneCamera(camera);
                DestroyScene(scene);
            }
        }
    }
}