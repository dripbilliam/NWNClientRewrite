#if NWNANALOG_STANDALONE
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Camera;
using CX.Ui;

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        internal Func<uint, string> Word = null!;
        internal Action<bool> Status = null!;
        internal Action<int> SelectPanel = null!;
        internal Action<uint, int, int, int> Radial = null!;
        internal Action<uint, int, int, uint> Unequip = null!;
        internal bool HasPlayerRepository => PlayerId != InventoryModel.Invalid && _repository?.Owner == PlayerId;

        internal string ItemName(uint oid) => Items.TryGetValue(oid, out var row) ? row.Name : "";

        internal void SendUnequip(uint oid, int x, int y, uint target)
        {
            if (!HasPlayerRepository) throw new InvalidOperationException("Retired inventory command owner.");
            if (Items.ContainsKey(oid)) Unequip(oid, x, y, target);
        }
    }

    public sealed unsafe partial class InventoryService
    {
        // FrameRegistry belongs to the process. BuildModels reads the current
        // service window and already does nothing while it is closed.
        private static bool _standaloneModels, _viewAttached, _ownsRegistration;
        private static InventoryWindow _inv = new();
        private static QuantityPrompt _gold = new();
        private static QuantityPrompt.FacePair _goldFaces = NewGoldFaces();
        private static TargetFire.CoverPick? _ownerCover;
        private static (ExtenderLog Log, HookService Hooks)? _device;
        internal static InventoryInput? StandaloneInput { get; private set; }
        // Draw takes a view and its scale state. Both views use the same ThemedSkin.
        internal static (bool Armed, string Missing) InventorySkin => (_skin.Raw.Armed, _skin.Raw.Missing);
        internal static InventoryWindow StandaloneWindow => _viewAttached ? _inv :
            throw new InvalidOperationException("No attached CX player inventory.");
        private static string PolicyPrefix => InventoryKnobs.G.Name + ".";

        internal static void InstallStandalone(ExtenderLog log, HookService hooks, InventoryInput input)
        {
            ArgumentNullException.ThrowIfNull(input);
            if (_device != null || input.PlayerId != InventoryModel.Invalid ||
                input.Word == null || input.SelectPanel == null || input.Status == null || input.Radial == null ||
                input.Move == null || input.Equip == null || input.Merge == null ||
                input.Unequip == null || input.Purchase == null || input.Sale == null || input.TargetItem == null ||
                input.LootStep == null || input.HideContainer == null || input.WorldCommand == null)
                throw new InvalidOperationException("Duplicate or incomplete inventory owner.");
            _device = (log, hooks);
            StandaloneInput = input;
            try { StartPlayerWindows(); }
            catch { ReleaseStandalone(); throw; }
        }

        private static void StartPlayerWindows()
        {
            var frames = FrameRegistry.Global;
            var device = _device ?? throw new InvalidOperationException("No inventory device.");
            if (_ready || _ownsRegistration || _window != null || _carry.Win != null || _goldState.Win != null ||
                TargetFire.CurrentCover != null || WindowSnap.HasSource(WindowSnap.Order.Inventory) ||
                RustHost.PolicyIsHoldable(PolicyPrefix) || frames.Sealed && !_standaloneModels ||
                frames.Names(FramePhase.Start).Count(n => n == "Inventory.models") != (_standaloneModels ? 1 : 0))
                throw new InvalidOperationException("CX inventory registration is occupied or late.");

            _ownsRegistration = true;
            try { new InventoryService().Initialize(device.Log, device.Hooks); }
            finally { _ownerCover = TargetFire.CurrentCover; }
            if (!_ready || !_standaloneModels || _ownerCover == null || _window == null || _carry.Win == null ||
                _goldState.Win == null || !WindowSnap.HasSource(WindowSnap.Order.Inventory) ||
                !RustHost.PolicyIsHoldable(PolicyPrefix) ||
                frames.Names(FramePhase.Start).Count(n => n == "Inventory.models") != 1)
                throw new InvalidOperationException("CX did not start the inventory service.");
            // CX constructs and registers these together. Keep them out of the
            // roll call until the player, catalog and language table are ready.
            UiHost.Unregister(_window);
            UiHost.Unregister(_carry.Win);
            UiHost.Unregister(_goldState.Win);
        }

        internal static void AttachStandalone(InventoryInput input, ReadOnlySpan<int> keys)
        {
            if (_viewAttached || !ReferenceEquals(input, StandaloneInput) || !input.HasPlayerRepository)
                throw new InvalidOperationException("Invalid CX inventory admission.");
            var files = TexRegistry.TextureFiles ?? throw new InvalidOperationException("Inventory has no catalog.");
            try
            {
                if (!_ready) StartPlayerWindows();
                _skin.Raw.BindCatalog(files);
                _inv.BindWindowKeys(keys);
                BindGold(_goldState.Win!, keys, input.Word, files);
                _inv.Word = input.Word;
                _inv.NameOf = input.ItemName;
                BindSearchFocus(_inv, _window!);
                input.BindInteraction(_inv);
                UiHost.Register(_window!);
                UiHost.Register(_carry.Win!);
                UiHost.Register(_goldState.Win!);
                _viewAttached = true;
            }
            catch { ResetStandalone(); throw; }
        }

        internal static void SetStandaloneVisible(bool show, bool notify)
        {
            if (!_viewAttached) throw new InvalidOperationException("Inventory view retired.");
            OnSetVisible(show, notify);
        }

        internal static void ResetStandalone()
        {
            if (!_ownsRegistration) return;
            ReleaseAssociate();
            _viewAttached = _ready = false;
            if (StandaloneInput != null)
            {
                StandaloneInput.Modal = false;
                StandaloneInput.ResetBarter();
                StandaloneInput.ResetControl();
                StandaloneInput.ResetInteraction();
                StandaloneInput.LosePointer();
            }
            RustHost.InvSetArmed(false);
            _inv.HoverItem = null;
            _inv.Hide();
            SyncKeyboard();
            _inv.StickyChanged = null;
            _inv.Act = null;
            _inv.NameOf = null;
            _gold.Hide();
            EndCarry();
            _goldState.EatDropUp = false;
            if (_goldState.Win != null) UiHost.Unregister(_goldState.Win);
            if (_carry.Win != null) UiHost.Unregister(_carry.Win);
            if (_window != null) UiHost.Unregister(_window);
            _goldState.Win = _carry.Win = _window = null;
            if (_ownerCover != null && ReferenceEquals(TargetFire.CurrentCover, _ownerCover))
                TargetFire.SetCover(null);
            _ownerCover = null;
            WindowSnap.UnregisterPlacing(PlacingFn);
            WindowSnap.Unregister(WindowSnap.Order.Inventory);
            ServerPolicy.ForbidKnobs(PolicyPrefix);
            _warmup.Reset();
            ReleaseGold();
            _skin.Raw.ReleaseStandalone();
            TextRig.ReleaseInventoryFaces(_scale.Owner, "inventory.gold");
            _inv = new();
            _gold = new();
            _goldFaces = NewGoldFaces();
            _goldState.Batch = _under = _over = _gridUnder = _gridOver = _lootUnder = _lootOver = null;
            _scale = new();
            _bagSeqAt = 0;
            _wasMoving = _stuckSaid = false;
            _log = null;
            _ownsRegistration = false;
        }

        internal static void ReleaseStandalone()
        {
            ResetStandalone();
            _device = null;
            StandaloneInput = null;
        }
    }
}

namespace CX.Ui
{
    public static unsafe partial class TextRig
    {
        // A queued request may outlive the surface, even when a new window
        // has the same face and dimensions. Only its own ticket can bake.
        private sealed record InventoryBake(string Face, float Large, float Small, string Owner);
        private static readonly Dictionary<string, InventoryBake> _inventoryBakes = new();

        internal static void CancelInventoryBake(string owner)
        {
            lock (_bakeLock) _inventoryBakes.Remove(owner);
        }

        internal static void QueueInventoryFaces(string face, float large, float small, string owner)
        {
            var request = new InventoryBake(face, large, small, owner);
            lock (_bakeLock) _inventoryBakes[owner] = request;
            System.Threading.ThreadPool.QueueUserWorkItem(BakeInventoryFaces, request, preferLocal: false);
        }

        private static void BakeInventoryFaces(InventoryBake request)
        {
            lock (_bakeLock)
            {
                if (!ReferenceEquals(_inventoryBakes.GetValueOrDefault(request.Owner), request)) return;
                _inventoryBakes.Remove(request.Owner);
                Faces(request.Face, request.Large, request.Small, request.Owner);
            }
        }

        // FacePair keeps its selected sizes private. Release just the pairs
        // actually requested by CX, including requests queued before the atlas.
        internal static void ReleaseInventoryFaces(params string[] owners)
        {
            lock (_bakeLock)
            {
                foreach (string owner in owners)
                {
                    _inventoryBakes.Remove(owner);
                    var faces = _early.Where(f => f.Owner == owner).Select(f => (f.Typeface, f.Px))
                        .Union(_holders.Where(h => h.Value.Contains(owner)).Select(h => h.Key)).ToArray();
                    foreach (var (face, px) in faces) ReleaseFace(face, px, owner);
                }
            }
        }
    }
}
#endif