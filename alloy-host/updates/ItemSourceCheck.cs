using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade
{
    // Use the same installed sword as the isolated server NUI fixture and
    // publish its appearance with the actual inventory admission code.
    internal sealed class ItemSourceCheck : NuiItemIcons.ILookInput
    {
        private readonly Dictionary<uint, InventoryAppearance> _items = new();
        private bool _disclosed;
        private int _reads;

        public NuiItemIcons.IKnownItem? Item(uint id)
        {
            _reads++;
            return _items.GetValueOrDefault(id);
        }

        public NuiItemIcons.LookRow Row(int baseItem) => throw new InvalidOperationException("Unexpected appearance lookup.");
        public NuiModelView.IViewport? OpenItem(int baseItem, ReadOnlySpan<ushort> models,
            ReadOnlySpan<byte> colors, ReadOnlySpan<string> names, int width, int height) =>
            throw new InvalidOperationException("Unexpected item viewport.");
        public NuiItemIcons.IconSource? Make(int baseItem, byte gender, byte effect, ReadOnlySpan<ushort> models,
            ReadOnlySpan<byte> colors, ReadOnlySpan<byte> partColors) =>
            throw new InvalidOperationException("Unexpected icon request.");

        internal InventoryAppearance Run(ExtenderLog log)
        {
            var bytes = TexRegistry.ReadResourceBytes("nw_wswls001", 2025, out var why)
                ?? throw new InvalidDataException("Missing installed sword. " + why);
            var doc = Gff.TryParse(bytes, out why) ?? throw new InvalidDataException(why);
            if (doc.FileType != "UTI " || !ImageNames.TryItem("@item:2a?1"u8, out var oid) || oid != 42)
                throw new InvalidDataException("Missing real GFF item or CX item id.");
            uint client = oid | ImageNames.ServerIdBit;
            int baseItem = checked((int)(doc.Top.Get("BaseItem")?.Integer ?? -1));
            int[] models = new int[19];
            for (int i = 0; i < 3; i++)
            {
                string key = "ModelPart" + (i + 1);
                models[i] = checked((int)(doc.Top.Get("x" + key)?.Integer ?? doc.Top.Get(key)?.Integer ?? 0));
            }
            int[] colors = new[] { "Leather1", "Leather2", "Cloth1", "Cloth2", "Metal1", "Metal2" }
                .Select(name => checked((int)(doc.Top.Get(name + "Color")?.Integer ?? 0))).ToArray();
            if (baseItem < 0 || models[0] == 0) throw new InvalidDataException("Invalid installed sword appearance.");
            void Publish() => InventoryAppearance.Publish(_items, client, baseItem, 0, models, colors);
            bool Admitted(uint id) => id == client && _disclosed;
            Publish();

            // Registering providers cannot advertise support before the
            // recorder and native policy session accept this exact owner.
            using (var waiting = NuklearContext.FromEmbeddedFont(log))
            {
                NuiItemIcons.StartStandalone(waiting.Live.Context, log, Admitted, () => this);
                try { ExpectUnbound(); }
                finally { NuiItemIcons.StopStandalone(waiting.Live.Context); }
            }

            static void ExpectUnbound()
            {
                if (Capabilities.Collect(Product.Version).Any(k => k.Name is "cx_cap_itemicon" or "cx_cap_lookicon"))
                    throw new InvalidDataException("The item input alone advertised image support.");
            }

            // First take the only context, then fail a server bind after its
            // item inputs attach. A later owner must be able to start.
            using (var foreign = NuklearContext.FromEmbeddedFont(log))
            {
                foreign.Bind();
                Rejected(() => { using var blocked = NuklearContext.FromServer(log, Admitted, () => this); });
                ExpectUnbound();
                if (!NuiFlush.OwnsStandalone(foreign.Live.Context) || !NuiItemIcons.InputsReleased)
                    throw new InvalidDataException("Failed bind displaced the original context or leaked item inputs.");
            }

            nint context;
            using (var owner = NuklearContext.FromServer(log, Admitted, () => this))
            using (var other = NuklearContext.FromEmbeddedFont(log))
            {
                context = owner.Live.Context;
                Rejected(() => NuiItemIcons.StartStandalone(other.Live.Context, log, Admitted, null));
                Rejected(() => NuiItemIcons.StopStandalone(other.Live.Context));
                Rejected(() => NuiItemIcons.StopStandalone(context));
                if (NuiItemIcons.Known(context, client) != null || _reads != 0)
                    throw new InvalidDataException("Undisclosed item reached the inventory.");
                _disclosed = true;
                if (NuiItemIcons.Known(other.Live.Context, client) != null ||
                    NuiItemIcons.Known(context, NuiModelDoll.InvalidId) != null || _reads != 0)
                    throw new InvalidDataException("Foreign or invalid owner read a live item.");
                var first = NuiItemIcons.Known(context, client);
                if (first == null || !ReferenceEquals(first, _items[client]) || first.BaseItem != baseItem ||
                    first.Models[0] != models[0]) throw new InvalidDataException("Missing live sword.");
                Publish();
                if (!ReferenceEquals(first, NuiItemIcons.Known(context, client)))
                    throw new InvalidDataException("Repeated delivery changed item identity.");
                _disclosed = false;
                if (NuiItemIcons.Known(context, client) != null || _reads != 2)
                    throw new InvalidDataException("Cached item survived withdrawal.");
                InventoryAppearance.Publish(_items, client, baseItem, -1, [], []);
                _disclosed = true;
                if (NuiItemIcons.Known(context, client) != null)
                    throw new InvalidDataException("Reused ID retained a removed appearance.");
                Publish();
                var next = NuiItemIcons.Known(context, client);
                if (next == null || next == first || !ReferenceEquals(next, _items[client]))
                    throw new InvalidDataException("Re-admission reused a retired item.");
                var sheet = TexRegistry.ReadResourceBytes("ihelm_001", ResTypes.Plt, out var reason)
                    ?? throw new InvalidDataException(reason ?? "No installed helm.");
                if (!PltImage.Parse(sheet, out int pw, out int ph, out _, out _, out reason))
                    throw new InvalidDataException(reason);
                Span<byte> name = stackalloc byte[CX.Services.Radial.RadialIcons.ResRefLen];
                name.Clear();
                "ihelm_001"u8.CopyTo(name);
                var frame = CX.Services.Radial.IconFrames.Read(name, true);
                bool objectLookup = SymbolMap.Require(log, "Window item identity", SymbolMap.AppManager, SymbolMap.GetGameObject);
                bool prepare = SymbolMap.Require(log, "Window item prepare", SymbolMap.NkLoadImg, SymbolMap.ExoResManGet);
                bool raster = SymbolMap.Require(log, "Window item sheet", SymbolMap.AurGetLayeredRasterWrapper, SymbolMap.PaletteImage);
                bool ready = ResLocate.Attach(out _);
                Console.WriteLine($"CX window sheet lookup={objectLookup} hooks={prepare} raster={raster} sheet={pw}x{ph} master={PltPalettes.Loaded} ready={ready} frame={frame.Known}");
                if (objectLookup || prepare || raster || ready || !PltPalettes.Loaded || pw != 64 || ph != 64 ||
                    !frame.Known || frame.Tw != pw || frame.Th != ph)
                    throw new InvalidDataException("Review item access control.");
                var active = Capabilities.Collect(Product.Version);
                if (active.Count(p => p == ("cx_cap_itemicon", 1)) != 1 || active.Count(p => p == ("cx_cap_lookicon", 1)) != 1)
                    throw new InvalidDataException("Missing or repeated active image capability.");
            }
            ExpectUnbound();
            if (NuiItemIcons.Known(context, client) != null || !NuiItemIcons.InputsReleased)
                throw new InvalidDataException("Detached inventory reached the session.");
            Console.WriteLine("CX window item=nw_wswls001 blocked=clean denied=unread retained=identity withdrawn=hidden same-id=fresh callbacks=released");
            return _items[client];
        }

        private static void Rejected(Action action)
        {
            try { action(); }
            catch (InvalidOperationException) { return; }
            throw new InvalidDataException("Invalid item input lifetime was accepted.");
        }
    }
}

namespace CX.Services.Nui
{
    internal static unsafe partial class NuiModelView
    {
        internal static void CheckHandRead(NuiModelDoll.ModelSlot slot) =>
            Serve(_s, _s.Views.Single(view => view.Slot == slot));

        internal static void CheckItemFrame(NuiModelDoll.ModelSlot slot, DbId[] pieces)
        {
            var view = _s.Views.Single(s => s.Slot == slot);
            if (!view.Built || view.BuiltTgt.Kind != TargetKind.Item || !view.HasBox || !view.Measured ||
                view.Stand != NuiModelFrame.Upright(view.BoxMax - view.BoxMin))
                throw new InvalidDataException("CX did not frame the installed item from its meshes.");
            foreach (var piece in pieces)
            {
                var def = SceneDb.ObjModel[piece.Index] ?? throw new InvalidDataException("Unloaded item part.");
                if (!NuiModelBounds.MeshBox(def, out var lo, out var hi) ||
                    System.Numerics.Vector3.Min(view.BoxMin, lo) != view.BoxMin ||
                    System.Numerics.Vector3.Max(view.BoxMax, hi) != view.BoxMax)
                    throw new InvalidDataException("CX item frame omitted " + def.Name);
            }
        }
    }

    internal static unsafe partial class NuiItemIcons
    {
        internal static bool InputsReleased => _owner == 0 && _disclosed == null && _looks == null &&
            _canvas == null && _layer == null && _tga == null && _b64 == null && _ref == null;
    }
}