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
        internal int X, Y, Slot = -1, Picks, Refused;
        internal Func<int, int, int>? StockHit;
        internal bool Accept = true;
        internal readonly List<(int Slot, long Packed, bool Sla)> Requests = [];

        internal int Pick(int x, int y)
        {
            ++Picks;
            return StockHit?.Invoke(x, y) ?? throw new InvalidDataException("The stock panel was released.");
        }

        internal bool Assign(int slot, long packed, bool sla)
        {
            if (!Accept) { ++Refused; return false; }
            Requests.Add((slot, packed, sla));
            return true;
        }

        internal void VerifyReleased()
        {
            var first = Requests.Single();
            int before = Picks;
            if (QuickbarNative.SlotAtScreen(X, Y) != -1 || QuickbarNative.AssignSpell(first.Slot, first.Packed) ||
                Picks != before || Requests.Count != 1 || Refused != 1)
                throw new InvalidDataException("Released player retained the spell drop callbacks.");
            Console.WriteLine("CX spell drop released, old hit and assignment refused");
        }
    }

    public sealed partial class SpellbookService
    {
        private static void DragSpell(SpellDropCheck bar, int x, int y)
        {
            var input = WindowInput;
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
        }

        internal static void CheckDrop(SpellDropCheck bar, bool reentry)
        {
            var input = WindowInput;
            var (x, y, spell) = _s.Book.CheckLeafHit(self: true);
            int sx = bar.X, sy = bar.Y;
            int oldX = input.MouseX, oldY = input.MouseY;
            DragSpell(bar, x, y);
            if (bar.Picks != 1 || bar.Requests.Count != 1)
                throw new InvalidDataException($"CX drop lost stock slot {bar.Slot} picks={bar.Picks} requests={bar.Requests.Count}.");
            var sent = bar.Requests.Single();
            var packed = RustHost.SpellPackId((ushort)spell, _s.Snap.Classes.Single().MultiClassIdx, 0, 0, false);
            if (sent != (bar.Slot, packed, false))
                throw new InvalidDataException($"Drop changed slot or spell data {sent}, wanted {bar.Slot}/{packed}.");
            try
            {
                input.Modal = true;
                // The sub-spell picker can report its choice after a modal has opened.
                if (QuickbarNative.SlotAtScreen(sx, sy) != -1 || QuickbarNative.AssignSpell(bar.Slot, packed))
                    throw new InvalidDataException("Modal leaked a spell drop or deferred assignment.");
                input.Modal = false;
                input.NuiCovered = true;
                if (QuickbarNative.SlotAtScreen(sx, sy) != -1) throw new InvalidDataException("NUI leaked a spell drop.");
                input.NuiCovered = false;
                if (QuickbarNative.SlotAtScreen(x, y) != -1 || bar.Picks != 1)
                    throw new InvalidDataException("Covered stock slot was consulted.");
                input.Focused = false;
                if (QuickbarNative.SlotAtScreen(sx, sy) != -1 || QuickbarNative.AssignSpell(bar.Slot, packed))
                    throw new InvalidDataException("Unfocused spell drop succeeded.");
                input.Focused = true;
                bar.Accept = false;
                if (QuickbarNative.AssignSpell(-1, packed) || QuickbarNative.AssignSpell(QuickbarNative.Buttons, packed) ||
                    QuickbarNative.AssignSpell(bar.Slot, packed) || bar.Refused != 1 || bar.Requests.Count != 1)
                    throw new InvalidDataException("CX lost a rejected spell assignment or submitted an invalid slot.");
            }
            finally
            {
                input.Focused = true;
                input.Modal = input.NuiCovered = false;
                input.MouseX = oldX;
                input.MouseY = oldY;
                bar.Accept = true;
            }
            Console.WriteLine($"CX spell drop reentry={reentry} spell={spell} stock={bar.Slot} picks=1 requests=1 packed=exact covered=refused");
        }
    }
}

namespace NWNAnalog.AlloyHost
{
    internal sealed partial class LiveArea
    {
        private static unsafe DbId QuickbarObject(SeamRegistry registry, string model)
        {
            var create = (delegate* unmanaged<nint, nint, nint, nint>)registry.Replacements
                .Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
            fixed (byte* p = System.Text.Encoding.UTF8.GetBytes(model + "\0"))
            {
                var id = Facade.ObjectId(create((nint)p, 0, 0));
                if (!SceneDb.Objects.Valid(id)) throw new InvalidDataException($"Missing quickbar model {model}.");
                SceneDb.ObjFlags[id.Index] |= ObjFlag.Gui;
                return id;
            }
        }

        // Build the stock strip from its installed models. Query the same CX scene and
        // use the exact same picker and bottom-origin pixel convention as QuickbarPick.
        internal static unsafe void CheckSpellDrop(SeamRegistry registry, SpellDropCheck bar, bool reentry, Action<SpellDropCheck, bool> drop,
            Action<DbId, DbId, DbId[]>? inspect = null)
        {
            if (!GuiPass.Screen(out int width, out int height)) throw new InvalidDataException("No GUI viewport.");
            var (scene, camera) = MapScene("pnl_quick_bar");
            var slots = Enumerable.Range(0, QuickbarLayout.Slots).Select(_ => new QuickControl()).ToArray();
            DbId panel = default;
            try
            {
                DbId Create(string model) => QuickbarObject(registry, model);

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
                    if (slot / QuickbarLayout.Slots != page) throw new InvalidDataException("Unexpected quickbar page.");
                    (bar.X, bar.Y, bar.Slot) = (x, y, slot);
                    bar.StockHit = (px, py) => PickQuickbar(scene, camera, panel, slots, page, px, height - py);
                    var view = QuickbarService.StandaloneInput ?? throw new InvalidDataException("No stock bar service.");
                    if (view.Active || QuickbarKnobs.Cx || QuickbarKnobs.Hidden.V)
                        throw new InvalidDataException("Unexpected pre-existing bar during installed stock drop.");
                    view.Active = true;
                    try
                    {
                        if (!QuickbarService.SnapRectOut(out var stock) || stock != r)
                            throw new InvalidDataException($"Stock quickbar snap {stock} disagrees with {r}.");
                        drop(bar, reentry);
                        inspect?.Invoke(scene, camera, slots.Select(s => s.Button).ToArray());
                    }
                    finally { view.Active = false; }
                    if (QuickbarService.SnapRectOut(out _) || QuickbarService.ExtraFrames.Length != 0)
                        throw new InvalidDataException("Stock target survived the end of the installed drop.");
                    Console.WriteLine($"CX quickbar stock slot={slot} snap=matched released=True");
                    return;
                }
                throw new InvalidDataException($"No exposed installed quickbar slot at {width}x{height} y={y} panel={r}.");
            }
            finally
            {
                bar.StockHit = null;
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