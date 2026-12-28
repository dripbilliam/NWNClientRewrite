using System.Numerics;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics;
using CX.Services.Nui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Exercise the same Show request used by CX cards and held images. The texture
// name, slot, camera, light and model must all come from CX's normal frame.
internal static unsafe class PreviewViewportCheck
{
    internal static (uint Image, int Width, int Height) Unbound { get; private set; }
    private static NewAurObjectFn _factory;
    private static Action? _beforeGui, _priorModelListener;

    internal static void Release()
    {
        NuiModelView.ReleaseStandalone();
        if (NuiKnobs.ModelView.Changed != _priorModelListener ||
            Capabilities.Collect(Product.Version).Any(p => p.Name == "cx_cap_modelview"))
            throw new InvalidDataException("Model service retained a device listener or availability.");
        Console.WriteLine("CX model capability shutdown=clean");
    }

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        // Control for the original executable. No synthetic SDL hook or game context.
        if (RustHost.NuiWidgetInit(hooks, 0) || RustHost.NuiHitInit(hooks))
            throw new InvalidDataException("Unexpected original NUI widget or window hook.");
        WindowScrollCheck.Original(hooks);
        NuiFlush.Install(log, hooks);
        if (NuiFlush.Stats() != "nui: engine (not armed)")
            throw new InvalidDataException("Unexpected original NUI flush.");
        // The parser can read the server's request even without a live window.
        const string document = """{"root":{"type":"image","value":"@model:jar","cx":{"model":{"target":"model:plc_x0_jar","size":"64x64"}}}}""";
        var plan = CxTranslate.Translate("modelview", document);
        if (plan.Headless || plan.Refused.Count != 0 || plan.Sets.Count != 2 ||
            !plan.Sets.Exists(s => s.Key == "model.jar.target" && s.Value == "model:plc_x0_jar") ||
            !plan.Sets.Exists(s => s.Key == "model.jar.size" && s.Value == "64x64") ||
            RustHost.NuiCxArmed || ServerPolicy.TryGet("model.jar.target", out _) ||
            ServerPolicy.TryGet("model.jar.size", out _))
            throw new InvalidDataException($"Unexpected policy control sets={plan.Sets.Count} refused={plan.Refused.Count} armed={RustHost.NuiCxArmed}.");
        Console.WriteLine("CX server model document parsed target and size, original hooks unarmed, no policy acquired.");
        WindowInputs.BindRecorder(log);
        NuiFlush.ReleaseStandalone();
        WindowInputs.BindRecorder(log);
        if (FrameRegistry.Global.Names(FramePhase.PrePresent).Count(name => name == "NuiFlush.record") != 1)
            throw new InvalidDataException("Window restart did not retain exactly one CX recorder.");
        Console.WriteLine("CX window restart retained one recorder.");
        WindowColorCheck.Register(log);
        NuiModelView.Init(log, hooks);
        if (FrameRegistry.Global.Names(FramePhase.PrePresent).Contains("NuiModelView.frame") ||
            Capabilities.Collect(Product.Version).Any(p => p.Name == "cx_cap_modelview"))
            throw new InvalidDataException("Original model service became available without the game.");
        uint image = NuiModelView.Show("jar", out int w, out int h);
        Unbound = (image, w, h);
        _priorModelListener = NuiKnobs.ModelView.Changed;
        NuiModelView.InstallStandalone(log, Open, Creature, static () => _appearance);
        if (Capabilities.Collect(Product.Version).Any(p => p.Name == "cx_cap_modelview"))
            throw new InvalidDataException("Unbound device advertised model views.");
        if (!FrameRegistry.Global.Register(FramePhase.PrePresent, 2, () => _beforeGui?.Invoke(),
                "preview test window withdrawal", log))
            throw new InvalidOperationException("Missing window lifetime test callback.");
        try { NuiModelView.InstallStandalone(log, Open, Creature, static () => _appearance); }
        catch (InvalidOperationException e) when (e.Message == "Cannot install CX model views.") { return; }
        throw new InvalidDataException("Duplicate CX model views installed.");
    }

    private static NuiModelView.IViewport? Open(string name, int w, int h)
    {
        if (_factory == null) throw new InvalidOperationException("Preview requested outside the current module.");
        return LiveArea.OpenNuiViewport(name, w, h, _factory);
    }

    internal static DbId CreateEffect(string name)
    {
        var rider = LiveArea.NewNuiModel(name, _factory);
        if (!SceneDb.Objects.Valid(rider)) throw new InvalidDataException("Missing installed effect " + name);
        return rider;
    }

    private static InstalledAppearance? _appearance;

    // Use the installed game producer for the bare root and idle, including
    // modular rows whose RACE cell alone is not a model name.
    private sealed class InstalledAppearance(string table) : NuiModelView.IAppearanceTable
    {
        private readonly int _count = CreaturePrefetch.Parse2da(table, ["RACE"]).Count;
        public int AppearanceRows() => _count;
        public int VisualEffectRows() => _inputs.GetProperty("effects").GetProperty("rows").GetInt32();
        public string? AppearanceCell(int row, string column) =>
            CreaturePrefetch.Parse2da(table, [column]).Single(r => r.Row == row).Values[0];
        private readonly JsonElement _inputs = LiveArea.CheckAppearanceData();
        public string? AppearanceBody(int row) => _inputs.GetProperty(row.ToString()).GetProperty("body").GetString();
        public string? AppearanceIdle(int row) => _inputs.GetProperty(row.ToString()).GetProperty("idle").GetString();
        public int Opens { get; private set; }

        public NuiModelView.IViewport? OpenBlank(int row, string model, int width, int height,
            NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet,
            NuiModelGear.Dressing? armor)
        {
            if (_appearance != this || model != AppearanceBody(row))
                throw new InvalidDataException("Unexpected installed appearance input.");
            Opens++;
            return right == null && left == null && helmet == null && armor == null ? Open(model, width, height)
                : LiveArea.OpenHandCheck(model, row, width, height, _factory, right, left, helmet, blank: true, armor: armor);
        }
    }

    internal static ReadOnlySpan<string> SwordParts => ItemInputs.Parts;

    // The original showcase sword requests three installed models, with no
    // ground substitute, colour palette or inventory object behind the look.
    private sealed class ItemInputs(SessionCatalog catalog) : NuiItemIcons.ILookInput
    {
        internal const string Helmet = "@look:001100000001000000000000000000000000000000000000000000000000000000000000000000000000010203040506";
        internal const string Sword = "item:@look:00010000003d000b000b0000000000000000000000000000000000000000000000000000000000000000010101010101";
        internal static readonly string[] Parts = ["wswls_b_061", "wswls_m_011", "wswls_t_011"];
        internal int Reads, Opens, ItemReads;
        internal bool Disclosed, FailHandRead;
        internal int? EmptyModel;
        internal readonly Dictionary<uint, InventoryAppearance> Inventory = new();
        internal bool Visible(uint id) => Disclosed && Inventory.ContainsKey(id);
        private string Table(string name) => System.Text.Encoding.Latin1.GetString(catalog.Read(name, 2017)
            ?? throw new InvalidDataException("Missing installed table " + name));

        public NuiItemIcons.LookRow Row(int baseItem)
        {
            Reads++;
            if (FailHandRead) throw new InvalidDataException("Interrupted hand catalog read.");
            var (_, cells) = CreaturePrefetch.Parse2da(Table("baseitems"),
                ["DefaultIcon", "ModelType", "ItemClass", "EquipableSlots"]).SingleOrDefault(r => r.Row == baseItem);
            if (cells == null) return default;
            uint slots = cells[3].StartsWith("0x", StringComparison.OrdinalIgnoreCase)
                ? Convert.ToUInt32(cells[3], 16) : uint.Parse(cells[3]);
            return new(true, cells[0], CreaturePrefetch.Parse2da(Table("iprp_visualfx"), ["Label"]).Count,
                CreaturePrefetch.Parse2da(Table("cloakmodel"), ["Model"]).Count,
                baseItem == EmptyModel ? 255 : int.Parse(cells[1]), cells[2], slots);
        }

        public NuiModelView.IViewport? OpenItem(int baseItem, ReadOnlySpan<ushort> models,
            ReadOnlySpan<byte> colors, ReadOnlySpan<string> names, int width, int height)
        {
            Opens++;
            if (Inventory.Count != 0)
            {
                var published = Inventory.Values.Single();
                if (!Disclosed || baseItem != published.BaseItem || !models.SequenceEqual(published.Models) ||
                    !colors.SequenceEqual(published.Colors) || !names.SequenceEqual(Parts))
                    throw new InvalidDataException("CX did not use the active inventory appearance.");
            }
            else if (baseItem != 1 || models.Length != 19 || models[0] != 61 || models[1] != 11 || models[2] != 11 ||
                colors.Length != 6 || colors.ContainsAnyExcept((byte)1) || !names.SequenceEqual(Parts))
                throw new InvalidDataException("CX changed the installed sword look.");
            return LiveArea.OpenNuiItemViewport(names, default, false, width, height, _factory);
        }

        public NuiItemIcons.IKnownItem? Item(uint clientId)
        {
            if (!Visible(clientId)) throw new InvalidOperationException("Read an undisclosed item.");
            ItemReads++;
            return Inventory[clientId];
        }

        internal readonly WindowLookCheck Icons = new();
        public NuiItemIcons.IconSource? Make(int baseItem, byte gender, byte effect, ReadOnlySpan<ushort> models,
            ReadOnlySpan<byte> colors, ReadOnlySpan<byte> partColors) =>
            Icons.Make(baseItem, gender, effect, models, colors, partColors);
    }

    private static void CheckMirrorRules(NuiSourceEffect[] sample)
    {
        var effect = sample[1];
        var rows = new NuiModelVfx.VfxRow[NuiModelVfx.MaxRows];
        Span<int> indices = stackalloc int[rows.Length];
        var changed = effect with { Declared = effect.Declared.ToArray() };
        changed.Declared[4] ^= 1;
        var clockOnly = effect with { Declared = effect.Declared.ToArray() };
        clockOnly.Declared[56] ^= 1;
        NuiSourceEffect[] mixed =
        [
            effect with { Shown = 0 }, effect with { Lasting = 0 }, effect with { Source = 42 },
            effect, effect, clockOnly, changed, effect with { Node = "impact" }, sample[0]
        ];
        int count = NuiModelVfx.Read(0, rows, null, mixed, indices);
        if (count != 4 || !indices[..count].SequenceEqual([3, 6, 7, 8]) || rows[0].Part != 0 || rows[2].Part != 1 ||
            rows[0].Transform == rows[1].Transform || rows[0].Transform != rows[2].Transform ||
            NuiModelVfx.Plan(rows, 1, [rows[1]], 1) != NuiModelVfx.Step.Rewear)
            throw new InvalidDataException($"Unexpected native mirror filtering count={count}.");
        try
        {
            NuiModelVfx.Read(0, rows, null, [effect with { Declared = new byte[639] }], indices);
            throw new InvalidDataException("Accepted an incomplete native effect declaration.");
        }
        catch (ArgumentException) { }
        Console.WriteLine("CX mirror rules filtered=3 duplicates=2 declared=rewear clock=stable malformed=refused");
    }

    private static WorldPlayer? _player;

    private sealed class WorldPlayer(DbId actor, DbId scene, int row, string table) : NuiModelView.ICreature
    {
        internal bool Decline;
        internal bool Current => ReferenceEquals(_player, this) && SceneDb.Objects.Valid(actor) &&
            SceneDb.ObjScene[actor.Index] == scene && SceneDb.Scenes.Valid(scene) && SceneDb.SceneIsWorld[scene.Index];
        public int Appearance => row;
        public string? AppearanceCell(string column) => Current
            ? CreaturePrefetch.Parse2da(table, [column]).Single(r => r.Row == row).Values[0] : null;
        public string? Idle => null;
        public NuiSourceEffect[] Physical = [];
        public int EffectReads { get; private set; }
        public NuiSourceEffect[] Effects()
        {
            if (!Current) throw new InvalidOperationException("Read from a released player.");
            ++EffectReads;
            return Physical;
        }

        internal static NuiSourceEffect[][] InstalledEffects()
        {
            var file = Environment.GetEnvironmentVariable("NWNANALOG_CHECK_SOURCES")
                ?? throw new InvalidDataException("Missing physical player input.");
            using var data = JsonDocument.Parse(File.ReadAllBytes(file));
            return data.RootElement.EnumerateArray().Select(sample => sample.EnumerateArray().Select(row =>
            {
                var values = row[9];
                var light = new NuiSourceLight(values[0].GetString()!, values[1].GetString()!, values[2].GetSingle(),
                    values[3].GetString()!, values[4].GetString()!, values[5].GetSingle(), values[6].GetSingle(), values[7].GetInt32() != 0);
                return new NuiSourceEffect(row[0].GetInt32(), row[1].GetUInt16(), row[2].GetByte(), row[3].GetByte(),
                    row[4].GetUInt32(), row[5].GetString()!, row[6].GetInt32(), row[7].GetInt32(),
                    Convert.FromHexString(row[8].GetString()!), light);
            }).ToArray()).ToArray();
        }
        public int Opens { get; private set; }

        public NuiModelView.IViewport? Open(int w, int h, NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left,
            NuiItemIcons.WearModel? helmet, NuiModelGear.Dressing? armor)
        {
            if (!Current || Decline) return null;
            if (armor != null) throw new InvalidDataException("Unexpected armor on the world actor.");
            var name = SceneDb.ObjModel[actor.Index]?.Name ?? throw new InvalidDataException("No current model.");
            Opens++;
            return right == null && left == null && helmet == null ? PreviewViewportCheck.Open(name, w, h)
                : LiveArea.OpenHandCheck(name, row, w, h, _factory, right, left, helmet);
        }
    }

    // No network object has been disclosed in the installed session. Only
    // the controlled pose subject exists. Never treat a DbId as a server ID.
    private static NuiModelView.ICreature? Creature(uint? id) =>
        !id.HasValue && _player is { Current: true } live ? live : null;

    private const string ModelDocument = """
        {"root":{"type":"image","value":"@model:jar","cx":{"model":{
          "size":"64x64","bg":"#000000ff","target":{"bind":"target"},"anim":{"bind":"anim"},
          "vfx":{"bind":"vfx"},"vfxmute":{"bind":"vfxmute"},
          "drag":{"bind":"drag"},"dragrange":{"bind":"dragrange"},"zoom":{"bind":"zoom"},
          "wear":{"bind":"wear"},"fitzone":{"bind":"fitzone"},"light":{"bind":"light"},"lightambient":{"bind":"lightambient"},
          "lightcolor":{"bind":"lightcolor"},"lightdir":{"bind":"lightdir"}}}}}
        """;

    private static uint Show()
    {
        uint tex = NuiModelView.Show("jar", out int w, out int h);
        if (w != 64 || h != 64) throw new InvalidDataException($"Wrong CX preview dimensions {w}x{h}.");
        return tex;
    }

    private static void CheckWindowInput(uint texture)
    {
        NuklearContext.CheckLocalInput((ctx, clear) =>
        {
            QueueWindow(ctx, texture);
            if (GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0 ||
                NuiFlush.StandaloneLive || NuiFlush.StandaloneCommands != 0)
                throw new InvalidDataException("Unexpected standalone NUI capture.");
            clear(true);
            Console.WriteLine($"CX viewport window control queued=True layers=0 draws=0 {NuiFlush.Stats()}");
        });
    }

    internal static void QueueWindow(nint ctx, uint texture, Nuklear.NativeImage? region = null,
        (int X, int Y, bool Down)? pointer = null)
    {
        if (!GuiPass.Screen(out int width, out int height) ||
            (NuiModelDoll.OfTexture(texture) is { } slot
                ? !slot.Rendered && !GuiPassVk.HasStandin(texture)
                : !VkTextures.Resident(texture)))
            throw new InvalidDataException("Missing live preview for the window.");
        var box = new Nuklear.Bounds { X = (width - 96) / 2, Y = (height - 96) / 2, W = 96, H = 96 };
        Nuklear.nk_input_begin(ctx);
        if (pointer is { } p)
        {
            Nuklear.nk_input_motion(ctx, p.X, p.Y);
            Nuklear.nk_input_button(ctx, Nuklear.Left, p.X, p.Y, p.Down ? 1 : 0);
        }
        Nuklear.nk_input_end(ctx);
        int shown = Nuklear.nk_begin_titled(ctx, "modelview", "modelview", box, Nuklear.NoScrollbar);
        try
        {
            if (shown == 0) throw new InvalidDataException("Nuklear refused the window.");
            Nuklear.nk_layout_row_dynamic(ctx, 72, 1);
            Nuklear.nk_image(ctx, region ?? Nuklear.nk_image_id(unchecked((int)texture)));
        }
        finally { Nuklear.nk_end(ctx); }
    }

    internal static void Run(ExtenderLog log, HookService hooks, SeamRegistry registry, SecondaryWindow window,
                             SessionCatalog catalog, DbId worldScene, Action finishLoading)
    {
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("Missing CX Vulkan device.");
        var frames = FrameRegistry.Global;
        if (frames.Names(FramePhase.PrePresent).Count(n => n == "NuiModelView.frame") != 1 ||
            frames.Names(FramePhase.PrePresent).Count(n => n == "NuiFlush.record") != 1 ||
            ServerPolicy.HasPrefix("model.jar.") || _factory != null)
            throw new InvalidDataException("Unexpected model view owner.");
        int objects = SceneDb.Objects.Live, scenes = SceneDb.Scenes.Live, cameras = SceneDb.Cameras.Live;
        _factory = (NewAurObjectFn)registry.Replacements.Single(r => r.Symbol == SymbolMap.NewCAurObject).Handler;
        uint id = 0;
        NuklearContext? owner = null;
        ServerNuiWindow? document = null;
        NuiModelView.StandaloneImage? widget = null;
        string? expectedRefusal = null;
        string expectedField = "target";
        string expectedReason = "appearance row unavailable";
        var artwork = new WindowItemArtworkCheck();
        var inputs = new ItemInputs(catalog);
        DbId scene = default, camera = default, model = default;
        try
        {
            RecorderCapabilityCheck.Run(log);
            HeldImageCheck.Login(log, artwork.Disclosed, () => inputs);
            var installedSword = new ItemSourceCheck().Run(log);
            OpenOwner(1);
            if (Show() != 0 || Show() != 0) throw new InvalidDataException("Unrendered texture was exposed.");
            for (int i = 0; i < 60 && id == 0; ++i)
            {
                Present();
                id = Show();
            }
            var slot = NuiModelDoll.OfTexture(id) ?? throw new InvalidDataException("No rendered CX preview. " + DbGui.Stats());
            scene = Facade.SceneId(slot.Doll.Scene);
            camera = Facade.CameraId(slot.Doll.Camera);
            model = Facade.ObjectId(slot.Doll.Model);
            if (!slot.Rendered || slot.Doll.Mounted == null || NuiModelDoll.OfScene(slot.Doll.Scene) != slot ||
                !SceneDb.Scenes.Valid(scene) || SceneDb.SceneIsWorld[scene.Index] ||
                SceneDb.CamScene[camera.Index] != scene || SceneDb.ObjScene[model.Index] != scene ||
                SceneDb.ObjModel[model.Index]?.Name != "plc_x0_jar" ||
                slot.Light != NuiModelLook.EngineLight)
                throw new InvalidDataException("Wrong mounted model, scene, camera or light.");
            fixed (byte* name = "@model:jar\0"u8)
            {
                if (!NuiModelView.IsModelName(name) || NuiModelView.Prepare(name))
                    throw new InvalidDataException("Unexpected original shared image owner.");
            }
            ReleaseOwner();
            if (NuiModelDoll.OfTexture(id) != slot || Show() != id)
                throw new InvalidDataException("The control card did not retain its own view across document close.");
            Console.WriteLine("CX original @model:jar Prepare unavailable, card texture still live after document and context close.");
            CheckWindowInput(id);
            WindowStyleCheck.Run(id);
            NuiModelView.ReleaseAreaViews();
            if (NuiModelDoll.OfTexture(id) != null || SceneDb.Objects.Valid(model))
                throw new InvalidDataException("The card image survived area release.");
            OpenOwner(2);
            slot = LoadWidget();
            long primed = NuiFlush.StandaloneFrames;
            using (var second = NuklearContext.FromEmbeddedFont(log))
            {
                RequireRejection(second.Bind);
                RequireRejection(() => NuiFlush.UnbindStandalone(second.Live.Context));
                RequireRejection(NuiFlush.ReleaseStandalone);
            }
            if (!CX.Ui.LoadScreen.PanelUp) throw new InvalidDataException("Missing loading control before GUI test.");
            Present(id, covered: true);
            if (NuiFlush.StandaloneFrames != primed + 1 || NuiFlush.StandaloneCommands != 0 || NuiFlush.StandaloneLayers != 0)
                throw new InvalidDataException("Window content leaked through the loading screen.");
            finishLoading();
            if (CX.Ui.LoadScreen.PanelUp) throw new InvalidDataException("CX retained the loading control.");
            Console.WriteLine("CX window queue cleared under the real loading control, released before drawing");
            var original = Present(id);
            if (original.Ink < 8) throw new InvalidDataException("Empty CX default-lit model.");
            Update("light", "server");
            Update("lightambient", "#ff0000");
            Update("lightcolor", "#000000");
            var red = Present(id);
            if (!slot.Light.Server || slot.Light.Ambient != Vector3.UnitX || slot.Light.Color != Vector3.Zero)
                throw new InvalidDataException("CX rejected server lighting.");
            Update("lightambient", "#00ff00");
            var green = Present(id);
            if (Resolve(widget!) != id || NuiModelDoll.OfTexture(id) != slot || slot.Light.Ambient != Vector3.UnitY ||
                red.Ink < 8 || red.Red <= red.Green || green.Ink < 8 || green.Green <= green.Red)
                throw new InvalidDataException($"CX preview changed owner or failed to shade {red} -> {green}.");
            Console.WriteLine($"CX viewport lit texture={id} red={red.Red} green={green.Green} submitted on same owner");

            // The server supplies a non-unit vector. Only CX may normalize it or
            // decide whether it applies. Remove just the mode, leaving the fields.
            Update("lightambient", "#000000");
            Update("lightcolor", "#ff0000");
            Update("lightdir", "0,0,2");
            var direct = Present(id);
            if (slot.Light.Dir != Vector3.UnitZ || slot.Light.Color != Vector3.UnitX ||
                slot.Light.Ambient != Vector3.Zero || direct.Red < 8 || direct.Red <= direct.Green)
                throw new InvalidDataException($"Missing CX directional model light {slot.Light}, {direct}.");
            Update("light", "");
            var restored = Present(id);
            if (Resolve(widget!) != id || NuiModelDoll.OfTexture(id) != slot || slot.Light != NuiModelLook.EngineLight ||
                Facade.ObjectId(slot.Doll.Model) != model || restored != original)
                throw new InvalidDataException($"CX retained the server light {original} -> {restored}.");
            Console.WriteLine($"CX viewport engine pixels={original.Ink} direct red={direct.Red} restored on same model");

            long commands = NuiFlush.StandaloneCommands;
            if (NuiFlush.StandaloneFrames != primed + 6 || commands < 5)
                throw new InvalidDataException("Window recorder lost a presentation.");
            CheckSibling(original);
            CheckQueuedRelease(original);
            StandinWindowCheck.Run(log, document!.Context, PresentArt);
            CheckModelPointer(slot);
            inputs.Icons.WithInputs(() => WindowWidgetCheck.Run(log, () => Present(),
                () => NuklearContext.FromServer(log, artwork.Disclosed, () => inputs), ItemInputs.Helmet, inputs.Icons));
            float menuPx = 0;
            inputs.Icons.WithInputs(() => menuPx = WindowConfigCheck.Run(log, () => Present(), catalog,
                artwork.Disclosed, () => inputs));
            inputs.Icons.WithInputs(() => WindowResourceCheck.Run(log, () => Present(), catalog,
                artwork.Disclosed, () => inputs));
            OpenOwner(3);
            var beforeHeld = CX.Ui.UiHost.Windows.ToArray();
            new HeldImageService().Initialize(log, hooks);
            var announced = Capabilities.Collect(Product.Version);
            if (!NuiHitTest.Armed || !NuiService.Activity.Counting || !NuiKnobs.HeldImage.V ||
                !announced.Contains(("cx_cap_lookicon", 1)) || !announced.Contains(("cx_cap_itemicon", 1)) ||
                CX.Engine.EngineFn.SdlGetMouseState != null || CX.Services.Radial.RadialIcons.Init(log) ||
                !beforeHeld.SequenceEqual(CX.Ui.UiHost.Windows) ||
                announced.Any(p => p.Name is "cx_cap_heldimage" or "cx_cap_heldpick"))
                throw new InvalidDataException("Unexpected original held-image service inputs.");
            Console.WriteLine("CX held original owner=live hits=armed icons=item,look sdl=absent radial=unavailable window=none caps=none");
            HeldImageCheck.Run(document!.Context, log, () => Present());
            byte[] plain = artwork.Run(document!.Context, PresentArt, inputs.Icons, ItemInputs.Helmet,
                disclose => HeldImageCheck.Artwork(document.Context, log, () => Present(), ItemInputs.Helmet, disclose));
            WindowNamedImageCheck.Run(document.Context, PresentRegion, plain);
            slot = LoadWidget();
            primed = NuiFlush.StandaloneFrames;
            if (Present(id) != original || NuiFlush.StandaloneFrames != primed + 1)
                throw new InvalidDataException("Rebound recorder did not display the same lit model.");

            const string listed = "175,247,243,153";
            var blind = SceneFeed.BlindLights;
            DbId[] CheckLights(LiveArea.IPreviewEffects mount, int applications, bool muted)
            {
                DbId owner = Facade.ObjectId(slot.Doll.Model);
                DbId localScene = Facade.SceneId(slot.Doll.Scene);
                var riders = mount.Riders;
                if (slot.Doll.Mounted != mount || slot.Doll.Creature != 0 || Resolve(widget!) != id ||
                    !SceneDb.Scenes.Valid(localScene) || localScene == worldScene || !SceneDb.Objects.Valid(owner) ||
                    mount.Calls != 4 * applications || mount.Rejected != applications || mount.Muted != muted ||
                    riders.Length != 3 || riders.Distinct().Count() != 3 || SceneFeed.BlindLights != blind)
                    throw new InvalidDataException($"Listed admission calls={mount.Calls} failed={mount.Rejected} riders={riders.Length} muted={mount.Muted}.");
                for (int i = 0; i < riders.Length; i++)
                {
                    var rider = riders[i];
                    if (!SceneDb.Objects.Valid(rider) || SceneDb.ObjModel[rider.Index]?.Name != "fx_light_clr" ||
                        (i == 2 ? SceneDb.ObjScene[rider.Index] != localScene || SceneDb.ObjAttachTo[rider.Index] != owner :
                            !SceneDb.ObjScene[rider.Index].IsNull || !SceneDb.ObjAttachTo[rider.Index].IsNull))
                        throw new InvalidDataException($"Wrong listed light or attachment at {i}.");
                }
                return riders;
            }

            void CheckLightsGone(DbId[] priorLights)
            {
                if (priorLights.Any(light => SceneDb.Objects.Valid(light)) || SceneFeed.BlindLights != blind)
                    throw new InvalidDataException("A preview left a light in the registry or changed the world selection.");
            }

            PoseSessionCheck.WithPlayer(log, hooks, registry, worldScene, actor =>
            {
                var definition = SceneDb.ObjModel[actor.Index] ?? throw new InvalidDataException("Missing player model.");
                string table = System.Text.Encoding.Latin1.GetString(catalog.Read("appearance", 2017)
                    ?? throw new InvalidDataException("Missing appearance table."));
                var row = CreaturePrefetch.Parse2da(table, ["RACE"]).Single(r => r.Row == 16);
                if (!string.Equals(row.Values[0], definition.Name, StringComparison.OrdinalIgnoreCase) ||
                    !NuiModelBounds.MeshBox(definition, out var min, out var max) || max.Z <= min.Z ||
                    NuiModelTarget.Parse("player").Kind != TargetKind.Player)
                    throw new InvalidDataException($"Missing installed player appearance {row.Values[0]} / {definition.Name}.");

                // App() dereferences the game manager before its first null check.
                // Probe each prerequisite independently. Never call through an absent slot.
                bool app = SymbolMap.Require(log, "Player window", SymbolMap.AppManager);
                bool lookup = SymbolMap.Require(log, "Player lookup", SymbolMap.GetGameObject);
                bool dress = SymbolMap.Require(log, "Player appearance", SymbolMap.NwcCreatureSetAppearance);
                if (NuiModelView.AdmittedCreature(null) != null) throw new InvalidDataException("Unexpected prior actor.");
                var admitted = new WorldPlayer(actor, worldScene, row.Row, table);
                _player = admitted;
                try
                {
                    if (!ReferenceEquals(NuiModelView.AdmittedCreature(null), admitted) ||
                        !string.Equals(admitted.AppearanceCell("RACE"), definition.Name, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("The native session did not get the active player.");
                    if (app || lookup || dress) throw new InvalidDataException("Review native creature access.");
                    Update("anim", "crun");
                    Update("target", "player");
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Stale widget texture before PrePresent.");
                    for (int i = 0; i < 60 && Resolve(widget!) == 0; ++i) Present();
                    if (Resolve(widget!) != id || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
                        SceneDb.Objects.Valid(model) || admitted.Opens != 1 || !slot.Rendered)
                        throw new InvalidDataException($"Player failed to replace the installed model opens={admitted.Opens}.");
                    var copy = Facade.ObjectId(slot.Doll.Model);
                    var view = Facade.SceneId(slot.Doll.Scene);
                    if (!SceneDb.Objects.Valid(copy) || copy == actor || view == worldScene || SceneDb.SceneIsWorld[view.Index] ||
                        SceneDb.ObjScene[copy.Index] != view || SceneDb.ObjScene[actor.Index] != worldScene ||
                        SceneDb.ObjModel[copy.Index] != definition)
                        throw new InvalidDataException("The player preview borrowed a world object or used unrelated geometry.");

                    Update("light", "server");
                    Update("lightcolor", "#000000");
                    Update("lightambient", "#ff0000");
                    var warm = Present(id);
                    Update("lightambient", "#00ff00");
                    var cool = Present(id);
                    if (warm.Red < 8 || warm.Red <= warm.Green || cool.Green < 8 || cool.Green <= cool.Red ||
                        admitted.Opens != 1 || Facade.ObjectId(slot.Doll.Model) != copy)
                        throw new InvalidDataException($"Missing player lighting {warm} -> {cool}.");
                    if (DbAnim.GetAnimation(copy, "crun", out float at, out _) == 0 || at <= 0)
                        throw new InvalidDataException("CX did not advance the actor preview.");
                    Update("light", "");
                    Present();
                    int epoch = ServerPolicy.Epoch;
                    var replacement = new WorldPlayer(actor, worldScene, row.Row, table);
                    _player = replacement;
                    if (Resolve(widget!) != 0 || admitted.Current)
                        throw new InvalidDataException("A previous appearance was exposed on readmission.");
                    Present();
                    var fresh = Facade.ObjectId(slot.Doll.Model);
                    if (Resolve(widget!) != id || replacement.Opens != 1 || !SceneDb.Objects.Valid(fresh) ||
                        SceneDb.Objects.Valid(copy) || SceneDb.Scenes.Valid(view) || fresh == actor ||
                        slot.Light != NuiModelLook.EngineLight || ServerPolicy.Epoch != epoch)
                        throw new InvalidDataException("The native preview failed to follow the current admission.");
                    _player = null;
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Withdrawal exposed the old image.");
                    Present();
                    document!.Tick();
                    if (Resolve(widget!) != 0 || SceneDb.Objects.Valid(fresh) ||
                        !SceneDb.Objects.Valid(actor) || SceneDb.ObjScene[actor.Index] != worldScene || ServerPolicy.Epoch != epoch)
                        throw new InvalidDataException("Withdrawing the player left a doll or changed the world.");
                    Console.WriteLine($"CX player window actor={definition.Name} row={row.Row} world=True app={app} lookup={lookup} dress={dress} red={warm.Red} green={cool.Green} clip=crun readmission=fresh withdrawal=clean");

                    _player = replacement;
                    Present();
                    var bare = Facade.ObjectId(slot.Doll.Model);
                    string token = NuiModelTarget.Parse(ItemInputs.Sword).Text;
                    if (Resolve(widget!) != id || !SceneDb.Objects.Valid(bare) ||
                        !RustHost.NuiItemIconsParseLook(System.Text.Encoding.ASCII.GetBytes(token), out var handLook) ||
                        NuiModelGear.HandOf(inputs.Row((int)handLook.BaseItem).EquipSlots) != NuiModelGear.RightHand ||
                        SymbolMap.Require(log, "Window equip", SymbolMap.NwcCreatureEquip))
                        throw new InvalidDataException("Unexpected installed hand input or game attachment access.");
                    const string shield = "@look:00390000000b000000000000000000000000000000000000000000000000000000000000000000000000010101010101";
                    DbId[] Equipped(bool withShield = false)
                    {
                        for (int retry = 0; retry < 60 && Resolve(widget!) == 0; ++retry) Present();
                        if (Resolve(widget!) != id || !slot.Rendered || !SceneDb.Objects.Valid(actor) ||
                            SceneDb.ObjScene[actor.Index] != worldScene || inputs.Opens != 0 ||
                            slot.Doll.Mounted is not NuiModelView.IPieceViewport equipped ||
                            slot.Gear.Input is not { Right: { } main } active || (active.Left != null) != withShield)
                            throw new InvalidDataException($"Missing mounted hands image={Resolve(widget!)} rendered={slot.Rendered} active={replacement.Current} itemViews={inputs.Opens} right={slot.Gear.Input?.Right?.BaseItem} left={slot.Gear.Input?.Left?.BaseItem} waiting={slot.Gear.Waiting} refused={slot.Gear.RefusedWhy}.");
                        var pieces = equipped.ItemPieces.ToArray();
                        if (pieces.Length != (withShield ? 5 : 4) || pieces[0] == actor ||
                            pieces[0] != Facade.ObjectId(slot.Doll.Model) || SceneDb.ObjModel[pieces[0].Index] != definition ||
                            main.BaseItem != handLook.BaseItem || !main.Names.SequenceEqual(ItemInputs.Parts) ||
                            withShield && active.Left?.BaseItem != 57)
                            throw new InvalidDataException("Wrong models on the preview.");
                        for (int i = 1; i < pieces.Length; ++i)
                        {
                            int at = pieces[i].Index;
                            int socket = DbAnim.PartByName(pieces[0], i == 4 ? "lforearm" : "rhand");
                            if (!SceneDb.Objects.Valid(pieces[i]) || SceneDb.ObjAttachTo[at] != pieces[0] ||
                                SceneDb.ObjAttachPart[at] != (socket < 0 ? SceneDb.ObjPartFirst[pieces[0].Index] : socket) ||
                                SceneDb.ObjModel[at]?.Name != (i == 4 ? active.Left!.Names[0] : main.Names[i - 1]) ||
                                SceneDb.ObjScene[at] != Facade.SceneId(slot.Doll.Scene) || (SceneDb.ObjFlags[at] & ObjFlag.Gui) == 0)
                                throw new InvalidDataException($"Wrong hand attachment {i}.");
                        }
                        return pieces;
                    }

                    void Retired(DbId[] previous)
                    {
                        if (previous.Any(piece => SceneDb.Objects.Valid(piece)))
                            throw new InvalidDataException("Retained an obsolete dressed copy.");
                    }

                    Update("wear", token);
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Stale image on wear change.");
                    Present();
                    var armed = Equipped();
                    Retired([bare]);
                    Update("light", "server");
                    Update("lightambient", "#ff0000");
                    var redHand = Present(id);
                    Update("lightambient", "#00ff00");
                    var greenHand = Present(id);
                    Update("wear", token);
                    Present();
                    if (redHand.Red < 8 || redHand.Red <= redHand.Green || greenHand.Green < 8 ||
                        greenHand.Green <= greenHand.Red || !armed.SequenceEqual(Equipped()))
                        throw new InvalidDataException($"Unstable lit hands {redHand} -> {greenHand}.");
                    // A malformed module row can advertise a hand without a
                    // model. The other valid selection must survive the refusal.
                    inputs.EmptyModel = 57;
                    expectedField = "wear";
                    expectedRefusal = shield;
                    expectedReason = "no standalone hand model";
                    Update("wear", token + " " + shield);
                    Present();
                    document!.Tick();
                    if (expectedRefusal != null || !armed.SequenceEqual(Equipped()))
                        throw new InvalidDataException("Invalid hand replaced an installed sword.");
                    inputs.EmptyModel = null;
                    Update("wear", token + "," + shield);
                    Present();
                    var both = Equipped(true);
                    Retired(armed);
                    Update("wear", "");
                    Present();
                    if (Resolve(widget!) != id || slot.Gear.Input is not { Right: null, Left: null })
                        throw new InvalidDataException("Server clear retained an equipped hand.");
                    Retired(both);

                    expectedField = "wear";
                    expectedRefusal = "@look:12";
                    expectedReason = "not an @look: string of hex fields";
                    Update("wear", expectedRefusal);
                    Present();
                    document!.Tick();
                    if (expectedRefusal != null || Resolve(widget!) != id || slot.Gear.Input!.Right != null)
                        throw new InvalidDataException("Malformed hand did not leave a live unmodified preview.");
                    Console.WriteLine("CX wear sword=right shield=left copy=lit repeat=stable clear=clean malformed=refused actor=live");
                    expectedField = "target";
                    expectedReason = "appearance row unavailable";

                    uint ownerId = installedSword.ItemId;
                    inputs.Inventory.Add(ownerId, installedSword);
                    Update("wear", "2a");
                    Present();
                    if (!slot.Gear.Waiting || inputs.ItemReads != 0 || slot.Gear.Input!.Right != null)
                        throw new InvalidDataException("CX did not wait for the actual item disclosure.");
                    int samePolicy = ServerPolicy.Epoch;
                    inputs.Disclosed = true;
                    long until = Environment.TickCount64 + 2500;
                    while (slot.Gear.Waiting && Environment.TickCount64 < until)
                    {
                        System.Threading.Thread.Sleep(25);
                        Present();
                    }
                    var firstHand = Equipped();
                    if (!ReferenceEquals(slot.Gear.Input!.Right?.Owner, installedSword) || inputs.ItemReads == 0)
                        throw new InvalidDataException("No current inventory owner for the held sword.");
                    InventoryAppearance.Publish(inputs.Inventory, ownerId, installedSword.BaseItem, -1, [], []);
                    InventoryAppearance.Publish(inputs.Inventory, ownerId, installedSword.BaseItem, installedSword.Gender,
                        Array.ConvertAll(installedSword.Models, x => (int)x), Array.ConvertAll(installedSword.Colors, x => (int)x));
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Reused item id exposed its predecessor.");
                    Present();
                    var nextHand = Equipped();
                    Retired(firstHand);
                    if (!ReferenceEquals(slot.Gear.Input!.Right?.Owner, inputs.Inventory[ownerId]) ||
                        ReferenceEquals(installedSword, inputs.Inventory[ownerId]))
                        throw new InvalidDataException("Stale held item identity.");
                    inputs.Disclosed = false;
                    int previousReads = inputs.ItemReads;
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Withdrawn hand was still visible.");
                    Present();
                    Retired(nextHand);
                    if (!slot.Gear.Waiting || slot.Gear.Input!.Right != null || Resolve(widget!) != id ||
                        inputs.ItemReads != previousReads || ServerPolicy.Epoch != samePolicy)
                        throw new InvalidDataException("The retired hand survived disclosure withdrawal.");
                    inputs.Disclosed = true;
                    Update("wear", "2a," + token);
                    Present();
                    var hidden = Equipped();
                    if (slot.Gear.Input!.Right!.Owner != null ||
                        !RustHost.NuiItemIconsParseLook(System.Text.Encoding.ASCII.GetBytes(shield), out var parsedShield))
                        throw new InvalidDataException("Last valid hand token did not win.");
                    int mixedEpoch = ServerPolicy.Epoch;
                    InventoryAppearance.Publish(inputs.Inventory, ownerId, installedSword.BaseItem, -1, [], []);
                    InventoryAppearance.Publish(inputs.Inventory, ownerId, (int)parsedShield.BaseItem, 0,
                        Array.ConvertAll(((ReadOnlySpan<ushort>)parsedShield.Models).ToArray(), x => (int)x),
                        Array.ConvertAll(((ReadOnlySpan<byte>)parsedShield.Colors).ToArray(), x => (int)x));
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Overridden hand ownership was lost.");
                    Present();
                    var mixed = Equipped(true);
                    Retired(hidden);
                    if (slot.Gear.Input!.Right!.Owner != null || ServerPolicy.Epoch != mixedEpoch ||
                        !ReferenceEquals(slot.Gear.Input.Left?.Owner, inputs.Inventory[ownerId]))
                        throw new InvalidDataException("Reused item failed to move to the other hand.");
                    inputs.Disclosed = false;
                    Present();
                    Retired(mixed);
                    Equipped();
                    if (!slot.Gear.Waiting) throw new InvalidDataException("No retry for withdrawn mixed hand.");
                    inputs.Inventory.Clear();
                    inputs.ItemReads = 0;
                    Update("wear", "");
                    Present();
                    if (slot.Gear.Waiting) throw new InvalidDataException("Retry survived the server clearing wear.");

                    replacement.Decline = true;
                    Update("wear", token);
                    Present();
                    if (slot.Gear.Input != null || Resolve(widget!) != 0 || slot.Doll.Mounted != null)
                        throw new InvalidDataException("Failed viewport retained the hand.");
                    Present();
                    replacement.Decline = false;
                    Update("wear", "");
                    Present();
                    Update("wear", token);
                    Present();
                    var recovered = Equipped();
                    _player = null;
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Player withdrawal exposed a held item.");
                    Present();
                    Retired(recovered);
                    if (slot.Gear.Input != null || !SceneDb.Objects.Valid(actor) || SceneDb.ObjScene[actor.Index] != worldScene)
                        throw new InvalidDataException("Hand ownership survived the actor.");
                    _player = replacement;
                    inputs.FailHandRead = true;
                    try
                    {
                        // Invoke the installed view directly so the test can catch
                        // the expected exception outside the native frame dispatcher.
                        NuiModelView.CheckHandRead(slot);
                        throw new InvalidDataException("Expected a failed hand lookup.");
                    }
                    catch (InvalidDataException e) when (e.Message == "Interrupted hand catalog read.") { }
                    finally { inputs.FailHandRead = false; }
                    if (slot.Gear.Input != null || slot.Doll.Mounted != null || Resolve(widget!) != 0)
                        throw new InvalidDataException("A failed initial read retained the window.");
                    Present();
                    var retried = Equipped();
                    Update("wear", "");
                    Update("light", "");
                    Present();
                    Retired(retried);

                    int originalSocket = DbAnim.PartByName(actor, "head_g");
                    Update("wear", ItemInputs.Helmet);
                    for (int n = 0; n < 60 && Resolve(widget!) == 0; ++n) Present();
                    if (Resolve(widget!) != id || slot.Gear.Input?.Helmet == null ||
                        slot.Doll.Mounted is not NuiModelView.IPieceViewport headView ||
                        headView.ItemPieces.Length != (originalSocket < 0 ? 1 : 2) ||
                        (headView.Head == 0) != (originalSocket < 0) || headView.ItemPieces[0] == actor)
                        throw new InvalidDataException("The mounted preview did not respect the actual helmet socket.");
                    var helmetBody = headView.ItemPieces.ToArray();
                    if (originalSocket >= 0 && (Facade.ObjectId(headView.Head) != helmetBody[1] ||
                        SceneDb.ObjAttachPart[helmetBody[1].Index] != DbAnim.PartByName(helmetBody[0], "head_g")))
                        throw new InvalidDataException("Helmet attached to the wrong owner.");
                    Update("wear", "");
                    Present();
                    Retired(helmetBody);
                    if (!replacement.Current || DbAnim.PartByName(actor, "head_g") != originalSocket ||
                        SceneDb.ObjScene[actor.Index] != worldScene || slot.Gear.Input?.Helmet != null)
                        throw new InvalidDataException("Helmet preview changed the admitted actor.");
                    Console.WriteLine($"CX helmet live socket={originalSocket >= 0} pieces={helmetBody.Length} actor=unchanged released=True");
                    _appearance = new InstalledAppearance(table);
                    try
                    {
                        Update("vfxmute", "1");
                        Update("vfx", listed);
                        Present();
                        var receiver = (LiveArea.IPreviewEffects)slot.Doll.Mounted!;
                        var lamps = CheckLights(receiver, 1, true);
                        Update("vfx", "");
                        Update("vfxmute", "0");
                        Present();
                        CheckLightsGone(lamps);
                        if (receiver.Riders.Length != 0 || !replacement.Current || SceneDb.ObjScene[actor.Index] != worldScene)
                            throw new InvalidDataException("The mounted list escaped the player preview.");
                        Console.WriteLine("CX listed player=16 private=3 actor=unchanged clear=clean");
                        var samples = WorldPlayer.InstalledEffects();
                        if (samples.Length != 12 || !samples[2].Select(x => (int)x.Row).SequenceEqual([175, 243, 153]) ||
                            samples[4][2].Row != 247 || samples[7].Length != 0 ||
                            samples[1][1] is not { Count: 1, FirstScope: 0, Declared.Length: 640 } ||
                            samples[1][0].Light is not { Attached: true } || samples[2][0].Light is not { Attached: false })
                            throw new InvalidDataException("Unexpected installed effect membership.");
                        var mirror = replacement;
                        var baselineBlind = SceneFeed.BlindLights;
                        DbId[] StepMirror(int sample, int additions, DbId[]? prior = null, bool fresh = false)
                        {
                            var expected = samples[sample];
                            mirror.Physical = expected;
                            int reads = mirror.EffectReads;
                            Present();
                            var view = (LiveArea.IPreviewEffects)slot.Doll.Mounted!;
                            var riders = view.Riders;
                            if (!mirror.Current || mirror.EffectReads != reads + 1 || view.Calls != additions ||
                                !view.PhysicalIds.SequenceEqual(expected.Select(record => record.Id)) ||
                                riders.Length != expected.Length || !view.Muted || Resolve(widget!) != id ||
                                SceneFeed.BlindLights != baselineBlind || SceneDb.ObjScene[actor.Index] != worldScene)
                                throw new InvalidDataException($"Mirror step {sample} calls={view.Calls}/{additions} reads={mirror.EffectReads - reads} ids={string.Join(',', view.PhysicalIds)}.");
                            if (prior != null)
                            {
                                if (fresh) CheckLightsGone(prior);
                                else if (!riders.Take(prior.Length).SequenceEqual(prior))
                                    throw new InvalidDataException("CX rebuilt an unchanged mirror prefix.");
                            }
                            for (int i = 0; i < riders.Length; i++)
                            {
                                var rider = riders[i];
                                if (!SceneDb.Objects.Valid(rider) || expected[i].Light is not { } input ||
                                    SceneDb.ObjModel[rider.Index]?.Name != input.Model ||
                                    (input.Attached ? SceneDb.ObjScene[rider.Index] != Facade.SceneId(slot.Doll.Scene) ||
                                        SceneDb.ObjAttachTo[rider.Index] != Facade.ObjectId(slot.Doll.Model) :
                                        !SceneDb.ObjScene[rider.Index].IsNull || !SceneDb.ObjAttachTo[rider.Index].IsNull))
                                    throw new InvalidDataException($"Wrong mirrored light state at {sample}/{i}.");
                            }
                            return riders;
                        }

                        CheckMirrorRules(samples[1]);
                        int previousCalls = receiver.Calls;
                        Update("vfxmute", "1");
                        Update("vfx", "all");
                        var oneLight = StepMirror(0, previousCalls + 1);
                        var pair = StepMirror(1, previousCalls + 2, oneLight);
                        StepMirror(1, previousCalls + 2, pair);
                        var three = StepMirror(2, previousCalls + 3, pair);
                        Update("wear", ItemInputs.Helmet);
                        var dressedLights = StepMirror(2, 3, three, true);
                        var restoredLights = StepMirror(3, 5, dressedLights, true);
                        var withDarkness = StepMirror(4, 6, restoredLights);
                        var twoPhysical = StepMirror(5, 8, withDarkness, true);
                        var darkness = StepMirror(6, 9, twoPhysical, true);
                        int priorReads = mirror.EffectReads;
                        _player = mirror = new WorldPlayer(actor, worldScene, row.Row, table);
                        var newOwner = StepMirror(6, 1, darkness, true);
                        StepMirror(7, 1, newOwner, true);
                        if (priorReads != replacement.EffectReads || !LiveClient.AllMirrorInputsUsed)
                            throw new InvalidDataException("Replaced actor read or missing physical curve admission.");
                        Console.WriteLine("CX mirror player=16 physical=8 append=stable detach=restored redress=fresh replacement=fresh clear=clean");
                        if (samples[8].Length != 1 || samples[9].Length != 1 || samples[10].Length != 2 ||
                            samples[11].Length != 0 || samples[8][0].Id == samples[9][0].Id || samples[9][0].Id == samples[10][0].Id ||
                            samples[10][0].Light is not { Attached: false } || samples[10][1].Light is not { Attached: true })
                            throw new InvalidDataException("Failed to replace the same physical light between reads.");
                        var originalLight = StepMirror(8, 2);
                        StepMirror(9, 2, originalLight);
                        var competed = StepMirror(10, 3, originalLight);
                        StepMirror(10, 3, competed);
                        StepMirror(11, 3, competed, true);
                        Console.WriteLine("CX mirror owner same=rebound prefix=rebound competing=one-attached replay=none");
                        Update("wear", "");
                        Update("vfxmute", "0");
                        Update("vfx", "");
                        Present();
                    }
                    finally { _appearance = null; }
                    Console.WriteLine("CX wear invalid=refused mixed=switched lookup=unwound retried=lit");
                    Console.WriteLine("CX wear id=2a late=lit reuse=fresh withdrawn=hidden retry=clear failed=clean restored=lit");
                }
                finally { _player = null; }
                if (admitted.Current || NuiModelView.AdmittedCreature(null) != null)
                    throw new InvalidDataException("Player input outlived its admission.");
            });
            string installedTable = System.Text.Encoding.Latin1.GetString(catalog.Read("appearance", 2017)
                ?? throw new InvalidDataException("Missing installed appearance table."));
            var source = new InstalledAppearance(installedTable);
            _appearance = source;
            try
            {
                if (NuiModelView.AdmittedCreature(null) != null || NuiModelTarget.AppearanceRows() != source.AppearanceRows())
                    throw new InvalidDataException("Expected the installed table without a world actor.");

                Update("anim", "ctaunt");
                Update("light", "server");
                Update("lightcolor", "#000000");
                Update("lightambient", "#ff0000");
                int opened = 0;
                DbId former = default, oldView = default, oldCamera = default;
                foreach (int row in new[] { 179, 127, 179 })
                {
                    string target = $"app:{row}";
                    var request = NuiModelTarget.Parse(target);
                    if (request.Kind != TargetKind.Appearance || request.Row != row || !NuiModelTarget.AppearanceKnown(row))
                        throw new InvalidDataException("Missing appearance row " + target);
                    string? name = NuiModelTarget.AppearanceCell(row, "RACE")?.Trim().ToLowerInvariant();
                    Update("target", target);
                    if (Resolve(widget!) != 0) throw new InvalidDataException("A new row exposed the previous image.");
                    for (int i = 0; i < 60 && Resolve(widget!) == 0; ++i) Present();
                    if (Resolve(widget!) != id || !slot.Rendered || source.Opens != ++opened ||
                        (opened > 1 && (SceneDb.Objects.Valid(former) || SceneDb.Scenes.Valid(oldView) || SceneDb.Cameras.Valid(oldCamera))))
                        throw new InvalidDataException($"CX failed row transition {row}, opens={source.Opens}.");
                    former = Facade.ObjectId(slot.Doll.Model);
                    oldView = Facade.SceneId(slot.Doll.Scene);
                    oldCamera = Facade.CameraId(slot.Doll.Camera);
                    if (!SceneDb.Objects.Valid(former) || SceneDb.ObjModel[former.Index]?.Name != name ||
                        SceneDb.ObjScene[former.Index] != oldView || !SceneDb.Scenes.Valid(oldView) ||
                        SceneDb.SceneIsWorld[oldView.Index] || !SceneDb.Cameras.Valid(oldCamera))
                        throw new InvalidDataException("CX did not mount the requested row " + target);
                    Update("lightambient", "#ff0000");
                    var rowRed = Present(id);
                    Update("lightambient", "#00ff00");
                    var rowGreen = Present(id);
                    if (rowRed.Red < 8 || rowRed.Red <= rowRed.Green || rowGreen.Green < 8 || rowGreen.Green <= rowGreen.Red ||
                        source.Opens != opened || Facade.ObjectId(slot.Doll.Model) != former ||
                        DbAnim.GetAnimation(former, "ctaunt", out float at, out _) == 0 || at <= 0)
                        throw new InvalidDataException($"Missing lit animated row {row} model={name} red={rowRed} green={rowGreen}.");
                    Console.WriteLine($"CX lit appearance row={row} model={name} clip=ctaunt red={rowRed.Red} green={rowGreen.Green} opens={opened}");
                }

                // The window currently draws app:179. Ask CX for the same key
                // through the shared model lookup used by cards and held images.
                const string ownerError = "game object source is not bound";
                expectedReason = ownerError;
                expectedRefusal = "app:179";
                try
                {
                    if (Show() != 0) throw new InvalidDataException("A card borrowed the window texture.");
                    RequireRejection(() => NuiModelView.BindSharedModels(document!.Context));
                    for (int i = 0; i < 8 && expectedRefusal != null; ++i)
                    {
                        Present(id);
                        document!.Tick();
                        if (Show() != 0)
                            throw new InvalidDataException("The unbound owned view unexpectedly rendered.");
                    }
                    if (expectedRefusal != null || Resolve(widget!) != id || !slot.Rendered ||
                        source.Opens != opened || !NuiModelTarget.AppearanceKnown(179))
                        throw new InvalidDataException("Unable to isolate the model owner input.");
                    Console.WriteLine("CX owned model original app=179 window=live shared=refused source=present");
                }
                finally
                {
                    NuiModelView.ReleaseAreaViews();
                    expectedReason = "appearance row unavailable";
                }

                nint modelContext = document!.Context;
                uint previousShared = 0;
                using (var other = NuklearContext.FromEmbeddedFont(log))
                {
                    RequireRejection(() => NuiModelView.BindSharedModels(other.Live.Context));
                    for (int pass = 0; pass < 2; ++pass)
                    {
                        NuiModelView.BindSharedModels(modelContext);
                        DbId copy = default, copyScene = default, copyCamera = default;
                        try
                        {
                            RequireRejection(() => NuiModelView.BindSharedModels(modelContext));
                            RequireRejection(NuiModelView.ReleaseStandalone);
                            RequireRejection(() => NuiModelView.UnbindSharedModels(other.Live.Context));
                            if (Show() != 0) throw new InvalidDataException("Shared view exposed an old texture.");
                            uint shared = 0;
                            for (int i = 0; i < 60 && shared == 0; ++i)
                            {
                                Present(id);
                                shared = Show();
                            }
                            var owned = NuiModelDoll.OfTexture(shared)
                                ?? throw new InvalidDataException("Missing owned appearance.");
                            copy = Facade.ObjectId(owned.Doll.Model);
                            copyScene = Facade.SceneId(owned.Doll.Scene);
                            copyCamera = Facade.CameraId(owned.Doll.Camera);
                            if (shared == id || shared == previousShared || Show() != shared ||
                                source.Opens != ++opened || !owned.Rendered || owned == slot ||
                                copy == former || copyScene == oldView || copyCamera == oldCamera ||
                                !SceneDb.Objects.Valid(copy) || SceneDb.ObjModel[copy.Index]?.Name != "c_hellhound" ||
                                !SceneDb.Cameras.Valid(copyCamera) || SceneDb.CamScene[copyCamera.Index] != copyScene ||
                                !SceneDb.Scenes.Valid(copyScene) || SceneDb.SceneIsWorld[copyScene.Index])
                                throw new InvalidDataException("Shared model did not own an independent CX view.");
                            previousShared = shared;
                            if (pass == 0) NuiModelView.ReleaseAreaViews();
                        }
                        finally { NuiModelView.UnbindSharedModels(modelContext); }
                        RequireRejection(() => NuiModelView.UnbindSharedModels(modelContext));
                        if (SceneDb.Objects.Valid(copy) || SceneDb.Scenes.Valid(copyScene) ||
                            SceneDb.Cameras.Valid(copyCamera) || NuiModelDoll.OfTexture(previousShared) != null ||
                            Resolve(widget!) != id || !SceneDb.Objects.Valid(former) || NuiModelDoll.OfTexture(id) != slot)
                            throw new InvalidDataException("Shared model retirement affected the wrong view.");
                    }
                }
                Console.WriteLine("CX owned model app=179 independent=2 reuse=exact foreign=refused area=clean detach=clean window=live");

                int epoch = ServerPolicy.Epoch;
                var replacement = new InstalledAppearance(installedTable);
                _appearance = replacement;
                if (Resolve(widget!) != 0) throw new InvalidDataException("Retired table exposed a stale image.");
                Present();
                if (Resolve(widget!) != id || replacement.Opens != 1 || SceneDb.Objects.Valid(former) ||
                    SceneDb.Scenes.Valid(oldView) || SceneDb.Cameras.Valid(oldCamera) || ServerPolicy.Epoch != epoch)
                    throw new InvalidDataException("Table replacement failed at unchanged policy.");
                var fresh = Facade.ObjectId(slot.Doll.Model);
                _appearance = null;
                if (Resolve(widget!) != 0) throw new InvalidDataException("Table withdrawal exposed a stale image.");
                expectedRefusal = "app:179";
                Present();
                document!.Tick();
                if (expectedRefusal != null || Resolve(widget!) != 0 || SceneDb.Objects.Valid(fresh) ||
                    ServerPolicy.Epoch != epoch || NuiModelTarget.AppearanceKnown(179))
                    throw new InvalidDataException("An unbound appearance escaped refusal.");
                _appearance = source;
                Present();
                if (Resolve(widget!) != id || source.Opens != opened + 1 || ServerPolicy.Epoch != epoch)
                    throw new InvalidDataException("A valid table failed to restore the row.");
                fresh = Facade.ObjectId(slot.Doll.Model);
                int mounts = source.Opens;
                DbId[] prior = [fresh];
                DbId priorScene = Facade.SceneId(slot.Doll.Scene);
                DbId priorCamera = Facade.CameraId(slot.Doll.Camera);
                void CheckReleasedRow()
                {
                    if (prior.Any(piece => SceneDb.Objects.Valid(piece)) ||
                        SceneDb.Scenes.Valid(priorScene) || SceneDb.Cameras.Valid(priorCamera))
                        throw new InvalidDataException("A row hand outlived its viewport.");
                }

                void CheckRowHand(int row)
                {
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Stale equipped row before the native frame.");
                    for (int n = 0; n < 60 && Resolve(widget!) == 0; ++n) Present();
                    CheckReleasedRow();
                    if (Resolve(widget!) != id || source.Opens != ++mounts || NuiModelView.AdmittedCreature(null) != null ||
                        slot.Doll.Mounted is not NuiModelView.IPieceViewport ownerView ||
                        slot.Gear.Input is not { Right: { Owner: null }, Left: null })
                        throw new InvalidDataException($"Missing row {row} with a literal sword.");
                    prior = ownerView.ItemPieces.ToArray();
                    priorScene = Facade.SceneId(slot.Doll.Scene);
                    priorCamera = Facade.CameraId(slot.Doll.Camera);
                    if (prior.Length != 4 || prior[0] != Facade.ObjectId(slot.Doll.Model) ||
                        SceneDb.ObjModel[prior[0].Index]?.Name != source.AppearanceBody(row) ||
                        SceneDb.SceneIsWorld[priorScene.Index] || !SceneDb.Cameras.Valid(priorCamera))
                        throw new InvalidDataException("The dressed row lost its private scene.");
                    int socket = DbAnim.PartByName(prior[0], "rhand");
                    if ((socket >= 0) != (row == 127))
                        throw new InvalidDataException($"Unexpected installed hand socket on row {row}.");
                    int parent = socket >= 0 ? socket : SceneDb.ObjPartFirst[prior[0].Index];
                    for (int index = 1; index < prior.Length; ++index)
                    {
                        int part = prior[index].Index;
                        if (!SceneDb.Objects.Valid(prior[index]) || SceneDb.ObjScene[part] != priorScene ||
                            SceneDb.ObjAttachTo[part] != prior[0] || SceneDb.ObjAttachPart[part] != parent ||
                            SceneDb.ObjModel[part]?.Name != ItemInputs.Parts[index - 1])
                            throw new InvalidDataException($"Incorrect equipped part {index} on row {row}.");
                    }
                    Update("lightambient", "#ff0000");
                    var red = Present(id);
                    Update("lightambient", "#00ff00");
                    var green = Present(id);
                    if (red.Red < 8 || red.Red <= red.Green || green.Green < 8 || green.Green <= green.Red ||
                        !ownerView.ItemPieces.SequenceEqual(prior) || !ReferenceEquals(slot.Doll.Mounted, ownerView) ||
                        DbAnim.GetAnimation(prior[0], "ctaunt", out float time, out _) == 0 || time <= 0)
                        throw new InvalidDataException($"Inconsistent lit row {row} with equipment.");
                }

                void RefusedRow(string target)
                {
                    expectedRefusal = target;
                    if (Resolve(widget!) != 0) throw new InvalidDataException("Retired table or row exposed the old image.");
                    Present();
                    document!.Tick();
                    CheckReleasedRow();
                    int reads = inputs.Reads;
                    Present();
                    Present();
                    if (expectedRefusal != null || inputs.Reads != reads || Resolve(widget!) != 0 ||
                        slot.Gear.Input != null || slot.Doll.Mounted != null || source.Opens != mounts)
                        throw new InvalidDataException("A failed row retained its hands or retried the catalog.");
                }

                Update("wear", NuiModelTarget.Parse(ItemInputs.Sword).Text);
                CheckRowHand(179);
                Update("target", "app:127");
                CheckRowHand(127);
                Update("target", "app:179");
                CheckRowHand(179);
                _appearance = null;
                RefusedRow("app:179");
                _appearance = source;
                CheckRowHand(179);
                Update("target", "app:65535");
                RefusedRow("app:65535");
                if (NuiModelTarget.AppearanceKnown(65535)) throw new InvalidDataException("Missing row became available.");
                Update("target", "app:127");
                CheckRowHand(127);
                Update("wear", "");
                Present();
                CheckReleasedRow();
                if (Resolve(widget!) != id || slot.Gear.Input?.Right != null || source.Opens != mounts + 1 ||
                    slot.Doll.Mounted is not NuiModelView.IPieceViewport bareRow || !bareRow.ItemPieces.IsEmpty)
                    throw new InvalidDataException("Appearance failed to return to the bare row.");
                Console.WriteLine("CX row hand actor=none 179=root 127=rhand 179=root lights=stable table=restored invalid=clean clear=clean");
                Console.WriteLine("CX appearance replaced withdrawn restored rejected=65535 no stale image or world actor");

                if (source.AppearanceBody(6) != "pmh0" || source.AppearanceIdle(6) != "pause1" ||
                    !RustHost.NuiItemIconsParseLook(System.Text.Encoding.ASCII.GetBytes(ItemInputs.Helmet), out var helmLook) ||
                    NuiModelGear.BodyOf(inputs.Row((int)helmLook.BaseItem).EquipSlots) != NuiModelGear.HeadSlot ||
                    !ObjectFns.ResourcePresent("helm_001"))
                    throw new InvalidDataException("Missing installed helmet, body or idle.");
                Update("anim", "");
                Update("target", "app:6");
                Update("fitzone", "0.75,1");
                Update("wear", ItemInputs.Helmet);
                DbId[] CheckHelmet(string name, InventoryAppearance? inventory = null)
                {
                    for (int frame = 0; frame < 60 && Resolve(widget!) == 0; ++frame) Present();
                    if (Resolve(widget!) != id || !slot.Rendered ||
                        slot.Doll.Mounted is not NuiModelView.IPieceViewport mountedHead || mountedHead.Head == 0 ||
                        slot.Gear.Input?.Helmet is not { } selected || !ReferenceEquals(selected.Owner, inventory) ||
                        !selected.Names.SequenceEqual([name]) || NuiModelView.AdmittedCreature(null) != null || inputs.Opens != 0)
                        throw new InvalidDataException($"Missing installed helmet {name}: {slot.Gear.RefusedWhy}.");
                    var worn = mountedHead.ItemPieces.ToArray();
                    if (worn.Length != 2 || !SceneDb.Objects.Valid(worn[0]) || !SceneDb.Objects.Valid(worn[1]) ||
                        Facade.ObjectId(mountedHead.Head) != worn[1] || Facade.ObjectId(slot.Doll.Model) != worn[0] ||
                        SceneDb.ObjModel[worn[0].Index]?.Name != source.AppearanceBody(6) ||
                        SceneDb.ObjModel[worn[1].Index]?.Name != name || SceneDb.ObjAttachTo[worn[1].Index] != worn[0] ||
                        SceneDb.ObjAttachPart[worn[1].Index] != DbAnim.PartByName(worn[0], "head_g") ||
                        SceneDb.ObjScene[worn[1].Index] != Facade.SceneId(slot.Doll.Scene) ||
                        DbAnim.GetAnimation(worn[0], "pause1", out float at, out _) == 0 || at <= 0)
                        throw new InvalidDataException($"Wrong head, parent or animation for {name}.");
                    int[] palette = [0, 256, 517, 774, 1027, 1028, 1281, 1282, 1536, 1536];
                    for (int layer = 0; layer < palette.Length; ++layer)
                        if (PltColors.Row(worn[1], layer) != palette[layer])
                            throw new InvalidDataException($"Wrong {name} palette layer {layer}.");
                    return worn;
                }
                var literal = CheckHelmet("helm_001");
                Update("lightambient", "#ff0000");
                var helmetRed = Present(id);
                Update("lightambient", "#00ff00");
                var helmetGreen = Present(id);
                if (helmetRed.Red <= helmetRed.Green || helmetGreen.Green <= helmetGreen.Red ||
                    !literal.SequenceEqual(CheckHelmet("helm_001")))
                    throw new InvalidDataException($"Helmet lighting or owner changed {helmetRed} -> {helmetGreen}.");
                Console.WriteLine($"CX helmet root=pmh0 idle=pause1 head=helm_001 socket=head_g palette=10 red={helmetRed.Red} green={helmetGreen.Green}");

                // Invalid metadata from a custom table cannot turn a head
                // selection into an item with no physical model.
                expectedField = "wear";
                expectedReason = "no standalone helmet model";
                expectedRefusal = ItemInputs.Helmet;
                inputs.EmptyModel = 17;
                Update("wear", ItemInputs.Helmet + " ");
                Present();
                document!.Tick();
                inputs.EmptyModel = null;
                if (expectedRefusal != null || slot.Gear.Input?.Helmet != null || slot.Doll.Mounted?.Head != 0 ||
                    literal.Any(part => SceneDb.Objects.Valid(part)))
                    throw new InvalidDataException("Invalid helmet kept its previous image.");
                expectedField = "target";
                expectedReason = "appearance row unavailable";

                var helmetBytes = TexRegistry.ReadResourceBytes("db_orcishhelm", 2025, out var helmetWhy)
                    ?? throw new InvalidDataException(helmetWhy);
                var template = Gff.TryParse(helmetBytes, out helmetWhy) ?? throw new InvalidDataException(helmetWhy);
                int helmetBase = checked((int)(template.Top.Get("BaseItem")?.Integer ?? -1));
                int helmetModel = checked((int)(template.Top.Get("ModelPart1")?.Integer ?? -1));
                if (template.FileType != "UTI " || helmetBase != 17 || helmetModel != 3)
                    throw new InvalidDataException("Missing installed helmet template.");
                var headId = installedSword.ItemId;
                var headWords = new int[19];
                headWords[0] = helmetModel;
                void SupplyHead() => InventoryAppearance.Publish(inputs.Inventory, headId, helmetBase, 0,
                    headWords, [1, 2, 3, 4, 5, 6]);
                inputs.Disclosed = true;
                SupplyHead();
                Update("wear", "2a");
                var knownHead = CheckHelmet("helm_003", inputs.Inventory[headId]);
                int wearEpoch = ServerPolicy.Epoch;
                SupplyHead();
                Present();
                if (!knownHead.SequenceEqual(CheckHelmet("helm_003", inputs.Inventory[headId])))
                    throw new InvalidDataException("Repeat delivery replaced the independent helmet.");
                InventoryAppearance.Publish(inputs.Inventory, headId, helmetBase, -1, [], []);
                SupplyHead();
                if (Resolve(widget!) != 0) throw new InvalidDataException("Reused helmet ID exposed its predecessor.");
                var nextHead = CheckHelmet("helm_003", inputs.Inventory[headId]);
                if (knownHead.Any(piece => SceneDb.Objects.Valid(piece)))
                    throw new InvalidDataException("Same-ID helmet retained the earlier model.");
                inputs.Disclosed = false;
                int readsBeforeWithdrawal = inputs.ItemReads;
                if (Resolve(widget!) != 0) throw new InvalidDataException("Withdrawn helmet is still visible.");
                Present();
                if (nextHead.Any(piece => SceneDb.Objects.Valid(piece)) || !slot.Gear.Waiting ||
                    inputs.ItemReads != readsBeforeWithdrawal || slot.Doll.Mounted?.Head != 0 ||
                    slot.Gear.Input?.Helmet != null || ServerPolicy.Epoch != wearEpoch)
                    throw new InvalidDataException("Wrong withdrawn head or item lifetime.");
                inputs.Inventory.Clear();
                inputs.ItemReads = 0;
                Update("wear", "");
                Update("fitzone", "");
                Present();
                if (slot.Gear.Waiting || slot.Doll.Mounted?.Head != 0)
                    throw new InvalidDataException("Cleared helmet kept a retry.");
                Console.WriteLine("CX helmet id=db_orcishhelm invalid=refused repeat=stable reuse=fresh withdrawn=hidden clear=clean");

                var chestData = LiveArea.CheckAppearanceData().GetProperty("armor");
                int chestBase = chestData.GetProperty("base").GetInt32();
                int[] chestWords = chestData.GetProperty("parts").EnumerateArray().Select(x => x.GetInt32()).ToArray();
                int[] chestColors = chestData.GetProperty("colors").EnumerateArray().Select(x => x.GetInt32()).ToArray();
                if (NuiModelGear.BodyOf(inputs.Row(chestBase).EquipSlots) != NuiModelGear.ChestSlot ||
                    chestWords.Length != 19 || chestColors.Length != 6 || chestData.GetProperty("models").GetArrayLength() != 18)
                    throw new InvalidDataException("Missing installed chest or wearable models.");
                void SupplyChest() => InventoryAppearance.Publish(inputs.Inventory, headId, chestBase, 0, chestWords, chestColors);
                inputs.Disclosed = true;
                SupplyChest();
                var cloakData = LiveArea.CheckAppearanceData().GetProperty("cloak");
                int cloakBase = cloakData.GetProperty("base").GetInt32();
                int[] cloakWords = new int[19];
                cloakWords[0] = cloakData.GetProperty("row").GetInt32();
                int[] cloakColors = cloakData.GetProperty("colors").EnumerateArray().Select(x => x.GetInt32()).ToArray();
                var cloakInfo = inputs.Row(cloakBase);
                if (NuiModelGear.BodyOf(cloakInfo.EquipSlots) != NuiModelGear.CloakSlot ||
                    cloakBase != 80 || cloakWords[0] != 3 || cloakInfo.CloakRows <= 0 || !NuiModelGuard.RowInTable(cloakWords[0], cloakInfo.CloakRows) ||
                    cloakData.GetProperty("models").GetArrayLength() != 2 ||
                    cloakData.GetProperty("together").GetArrayLength() != 17 ||
                    !ObjectFns.ResourcePresent("pmh0_cloak_002"))
                    throw new InvalidDataException("Missing installed cloak or wearable model.");
                const uint cloakId = ImageNames.ServerIdBit | 0x19u;
                void SupplyCloak() => InventoryAppearance.Publish(inputs.Inventory, cloakId, cloakBase, 0, cloakWords, cloakColors);
                DbId[] CheckOutfit(InventoryAppearance? known, bool dyed = false, InventoryAppearance? cloak = null,
                    bool literal = false, bool chest = true, bool waiting = false)
                {
                    bool cloaked = cloak != null || literal;
                    for (int frame = 0; frame < 60 && Resolve(widget!) == 0; ++frame) Present();
                    var gear = slot.Gear;
                    if (Resolve(widget!) != id || !slot.Rendered || gear.Dress.Armor != chest || gear.Dress.Cloak != cloaked ||
                        gear.Input == null || !ReferenceEquals(gear.Input.ArmorOwner, known) ||
                        !ReferenceEquals(gear.Input.CloakOwner, cloak) || gear.Waiting != waiting ||
                        slot.Doll.Mounted is not NuiModelView.IPieceViewport armorView ||
                        inputs.Opens != 0 || NuiModelView.AdmittedCreature(null) != null)
                        throw new InvalidDataException($"Wrong mounted outfit {gear.RefusedWhy}.");
                    var body = armorView.ItemPieces.ToArray();
                    var recipe = cloaked ? cloakData.GetProperty(chest ? "together" : "models")
                        : chestData.GetProperty(dyed ? "dyed" : "models");
                    var area = Facade.SceneId(slot.Doll.Scene);
                    if (body.Length != recipe.GetArrayLength() || body[0] != Facade.ObjectId(slot.Doll.Model) ||
                        SceneDb.SceneIsWorld[area.Index] || DbAnim.GetAnimation(body[0], "pause1", out float at, out _) == 0 || at <= 0)
                        throw new InvalidDataException("Wrong armor scene, body or idle.");
                    for (int i = 0; i < body.Length; i++)
                    {
                        var part = recipe[i];
                        var piece = body[i];
                        if (!SceneDb.Objects.Valid(piece) || SceneDb.ObjScene[piece.Index] != area ||
                            SceneDb.ObjModel[piece.Index]?.Name != part.GetProperty("model").GetString())
                            throw new InvalidDataException($"Wrong outfit piece at {i}.");
                        if (cloaked && i == body.Length - 1)
                        {
                            if (DbAnim.Grafted(piece.Index) || SceneDb.ObjAttachTo[piece.Index] != body[0] ||
                                SceneDb.ObjAttachPart[piece.Index] != SceneDb.ObjPartFirst[body[0].Index] ||
                                SceneDb.ObjModel[piece.Index]?.Name != "pmh0_cloak_002")
                                throw new InvalidDataException("Cloak is not attached to the body's root.");
                        }
                        else if (i > 0 && (!DbAnim.Grafted(piece.Index) || SceneDb.ObjSeamAppendOwner[piece.Index] != body[0]))
                            throw new InvalidDataException($"Invalid armor owner at {i}.");
                        var rows = part.GetProperty("plt_rows");
                        for (int layer = 0; layer < 10; layer++)
                            if (PltColors.Row(piece, layer) != rows[layer].GetInt32())
                                throw new InvalidDataException($"Wrong armor palette on piece {i} layer {layer}.");
                    }
                    return body;
                }
                Update("wear", "2a");
                var equipped = CheckOutfit(inputs.Inventory[headId]);
                Update("lightambient", "#ff0000");
                var armorRed = Present(id);
                Update("lightambient", "#00ff00");
                var armorGreen = Present(id);
                SupplyChest();
                Present();
                if (armorRed.Red <= armorRed.Green || armorGreen.Green <= armorGreen.Red ||
                    !equipped.SequenceEqual(CheckOutfit(inputs.Inventory[headId])))
                    throw new InvalidDataException($"Chest light or identity changed {armorRed} -> {armorGreen}.");
                Console.WriteLine($"CX armor nw_aarcl001 pmh0 grafts=17 palette=180 red={armorRed.Red} green={armorGreen.Green} repeat=stable");
                int inventoryEpoch = ServerPolicy.Epoch;
                InventoryAppearance.Publish(inputs.Inventory, headId, chestBase, -1, [], []);
                SupplyChest();
                if (Resolve(widget!) != 0) throw new InvalidDataException("Stale armor after ID reuse.");
                var secondSuit = CheckOutfit(inputs.Inventory[headId]);
                if (equipped.Any(piece => SceneDb.Objects.Valid(piece))) throw new InvalidDataException("Old armor remained.");
                int armorReads = inputs.ItemReads;
                inputs.Disclosed = false;
                if (Resolve(widget!) != 0) throw new InvalidDataException("Undisclosed chest remained visible.");
                Present();
                if (secondSuit.Any(piece => SceneDb.Objects.Valid(piece)) || slot.Gear.Dress.Armor ||
                    slot.Gear.Input?.ArmorOwner != null || !slot.Gear.Waiting || inputs.ItemReads != armorReads ||
                    ServerPolicy.Epoch != inventoryEpoch)
                    throw new InvalidDataException("Withdrawn armor remained mounted.");
                // CX parses the literal with one per-part color on the torso.
                string chestLook = "@look:00104d00" + string.Concat(chestWords.Select(word => word.ToString("x4"))) +
                    string.Concat(chestColors.Select(value => value.ToString("x2"))) +
                    Convert.ToHexString(chestData.GetProperty("channels").EnumerateArray().Select(v => v.GetByte()).ToArray());
                Update("wear", chestLook);
                var dyedBody = CheckOutfit(null, dyed: true);
                if (slot.Gear.Dress.ArmorPartColors[42] != 42 || PltColors.Row(dyedBody[8], 6) != 1280 + 42)
                    throw new InvalidDataException("CX lost the torso's selected color.");
                Update("target", "app:127");
                Update("wear", "");
                Present();
                if (dyedBody.Any(piece => SceneDb.Objects.Valid(piece)) || slot.Gear.Dress.Armor || slot.Gear.Input != null ||
                    slot.Gear.Waiting || slot.Doll.Mounted is not NuiModelView.IPieceViewport reset || !reset.ItemPieces.IsEmpty)
                    throw new InvalidDataException("Stale dressing after switching to a bare row.");
                Console.WriteLine("CX armor reuse=fresh withdrawal=hidden literal=dyed torso=42 clear=clean");

                inputs.Inventory.Clear();
                inputs.ItemReads = 0;
                inputs.Disclosed = true;
                SupplyCloak();
                Update("target", "app:6");
                Update("wear", "19");
                var cloakOnly = CheckOutfit(null, cloak: inputs.Inventory[cloakId], chest: false);
                Update("lightambient", "#ff0000");
                var cloakRed = Present(id);
                Update("lightambient", "#00ff00");
                var cloakGreen = Present(id);
                SupplyCloak();
                Present();
                if (cloakRed.Red <= cloakRed.Green || cloakGreen.Green <= cloakGreen.Red ||
                    !cloakOnly.SequenceEqual(CheckOutfit(null, cloak: inputs.Inventory[cloakId], chest: false)))
                    throw new InvalidDataException($"Cloak light or identity changed {cloakRed} -> {cloakGreen}.");
                Console.WriteLine($"CX cloak x2_it_mcloak001 row=3 model=pmh0_cloak_002 attached=root red={cloakRed.Red} green={cloakGreen.Green} repeat=stable");
                InventoryAppearance.Publish(inputs.Inventory, cloakId, cloakBase, -1, [], []);
                SupplyCloak();
                if (Resolve(widget!) != 0) throw new InvalidDataException("Stale cloak on ID reuse.");
                var newCloak = CheckOutfit(null, cloak: inputs.Inventory[cloakId], chest: false);
                if (cloakOnly.Any(piece => SceneDb.Objects.Valid(piece))) throw new InvalidDataException("Stale cloak owner.");

                SupplyChest();
                Update("wear", "2a,19");
                var combined = CheckOutfit(inputs.Inventory[headId], cloak: inputs.Inventory[cloakId]);
                if (newCloak.Any(piece => SceneDb.Objects.Valid(piece)) ||
                    combined.Any(piece => SceneDb.ObjModel[piece.Index]?.Name is "pmh0_shor015" or "pmh0_shol015"))
                    throw new InvalidDataException("Original cloak or covered shoulders still present.");
                var checkRetiredProgram = ActorProgramCheck.Run(combined, LiveArea.CheckAppearanceData(), () => Present(id));
                int cloakEpoch = ServerPolicy.Epoch;
                InventoryAppearance.Publish(inputs.Inventory, cloakId, cloakBase, -1, [], []);
                if (Resolve(widget!) != 0) throw new InvalidDataException("Stale cloak after withdrawal.");
                var uncovered = CheckOutfit(inputs.Inventory[headId], waiting: true);
                if (combined.Any(piece => SceneDb.Objects.Valid(piece)) || ServerPolicy.Epoch != cloakEpoch ||
                    !uncovered.Any(piece => SceneDb.ObjModel[piece.Index]?.Name == "pmh0_shor015") ||
                    !uncovered.Any(piece => SceneDb.ObjModel[piece.Index]?.Name == "pmh0_shol015"))
                    throw new InvalidDataException("The chest did not recover its uncovered shoulders.");

                checkRetiredProgram();

                string CloakLook(int number) => $"@look:{cloakBase:x4}0000{number:x4}" + new string('0', 18 * 4) +
                    string.Concat(cloakColors.Select(value => value.ToString("x2")));
                string cloakText = CloakLook(cloakWords[0]);
                SupplyCloak();
                Update("wear", "19," + cloakText);
                var literalCloak = CheckOutfit(null, literal: true, chest: false);
                Update("wear", cloakText + ",19");
                var disclosedCloak = CheckOutfit(null, cloak: inputs.Inventory[cloakId], chest: false);
                if (literalCloak.Any(piece => SceneDb.Objects.Valid(piece)))
                    throw new InvalidDataException("Cloak priority did not replace the literal.");
                expectedField = "wear";
                expectedReason = $"cloak model {cloakInfo.CloakRows} is past the rows the client's cloakmodel.2da has";
                expectedRefusal = CloakLook(cloakInfo.CloakRows);
                Update("wear", expectedRefusal);
                Present();
                document!.Tick();
                if (expectedRefusal != null || slot.Gear.Dress.Cloak || slot.Gear.Waiting ||
                    slot.Gear.Input?.CloakOwner != null || disclosedCloak.Any(piece => SceneDb.Objects.Valid(piece)) ||
                    slot.Doll.Mounted is not NuiModelView.IPieceViewport bareCloak || !bareCloak.ItemPieces.IsEmpty)
                    throw new InvalidDataException("An out-of-range cloak row retained the last model.");
                expectedField = "target";
                expectedReason = "appearance row unavailable";
                inputs.Disclosed = false;
                Update("wear", cloakText);
                var lastCloak = CheckOutfit(null, literal: true, chest: false);
                Update("target", "app:127");
                Update("wear", "");
                Present();
                if (lastCloak.Any(piece => SceneDb.Objects.Valid(piece)) || slot.Gear.Dress.Cloak ||
                    slot.Gear.Input != null || slot.Gear.Waiting ||
                    slot.Doll.Mounted is not NuiModelView.IPieceViewport nextRow || !nextRow.ItemPieces.IsEmpty)
                    throw new InvalidDataException("Cloak-only dressing survived the target change.");
                Console.WriteLine("CX cloak reuse=fresh shoulders=hidden,restored priority=last invalid=refused clear=clean");

                Update("target", "app:3");
                Update("wear", CloakLook(2));
                for (int frame = 0; frame < 60 && Resolve(widget!) == 0; ++frame) Present();
                if (Resolve(widget!) != id || slot.Doll.Mounted is not NuiModelView.IPieceViewport halfling ||
                    halfling.ItemPieces.Length != 2)
                    throw new InvalidDataException("Missing halfling and cloak.");
                var cape = halfling.ItemPieces[1];
                ActorProgramCheck.CheckCloak(cape, LiveArea.CheckAppearanceData(), () => Present(id));
                Update("wear", "");
                Present();
                if (SceneDb.Objects.Valid(cape)) throw new InvalidDataException("Retained halfling cloak.");

                Update("target", "app:16");
                Update("vfxmute", "1");
                for (int frame = 0; frame < 60 && Resolve(widget!) == 0; ++frame) Present();
                if (Resolve(widget!) != id || slot.Doll.Mounted is not LiveArea.IPreviewEffects cleanView ||
                    source.VisualEffectRows() <= 247 || !ObjectFns.ResourcePresent("fx_light_clr") ||
                    NuiModelVfx.Parse(listed).Length != 4 || slot.Doll.Creature != 0)
                    throw new InvalidDataException($"Missing inputs image={Resolve(widget!)}/{id}, mounted={slot.Doll.Mounted is LiveArea.IPreviewEffects}, rows={source.VisualEffectRows()}, model={ObjectFns.ResourcePresent("fx_light_clr")}, parsed={NuiModelVfx.Parse(listed).Length}, actor={slot.Doll.Creature != 0}.");
                Update("vfx", listed);
                Present();
                var firstLights = CheckLights(cleanView, 1, true);
                int clears = cleanView.Clears;
                Update("lightambient", "#ff0000");
                Present();
                Update("lightambient", "#00ff00");
                Present();
                if (cleanView.Clears != clears || !firstLights.SequenceEqual(CheckLights(cleanView, 1, true)))
                    throw new InvalidDataException("Ambient input restarted the effect list.");

                Update("vfxmute", "0");
                Present();
                CheckLightsGone(firstLights);
                var audible = CheckLights(cleanView, 2, false);
                var badRow = source.VisualEffectRows().ToString(System.Globalization.CultureInfo.InvariantCulture);
                if (!NuiModelVfx.Problem(badRow, source.VisualEffectRows(), out string badPart, out string badReason))
                    throw new InvalidDataException("The installed visualeffects limit is not enforced.");
                expectedField = "vfx";
                expectedReason = $"{badPart}: {badReason}";
                expectedRefusal = badRow;
                Update("vfx", badRow);
                Present();
                document!.Tick();
                CheckLightsGone(audible);
                if (expectedRefusal != null || cleanView.Calls != 8 || cleanView.Riders.Length != 0)
                    throw new InvalidDataException("An invalid row reached the receiver.");

                Update("vfx", listed);
                Update("vfxmute", "1");
                Present();
                var beforeSwitch = CheckLights(cleanView, 3, true);
                Update("target", "app:6");
                Update("wear", ItemInputs.Helmet);
                Update("vfxmute", "0");
                Present();
                for (int frame = 0; frame < 60 && Resolve(widget!) == 0; ++frame) Present();
                CheckLightsGone(beforeSwitch);
                if (cleanView.Calls != 12 || cleanView.Riders.Length != 0 ||
                    slot.Doll.Mounted is not LiveArea.IPreviewEffects nextView || nextView == cleanView)
                    throw new InvalidDataException("A retired preview received the new effect inputs.");
                var afterSwitch = CheckLights(nextView, 1, false);
                Update("vfx", "");
                Present();
                CheckLightsGone(afterSwitch);
                if (nextView.Riders.Length != 0 || nextView.Calls != 4)
                    throw new InvalidDataException("Clearing left a listed effect in the mounted preview.");

                expectedReason = "creature source is not bound";
                expectedRefusal = "all";
                Update("vfx", "all");
                Present();
                document!.Tick();
                if (expectedRefusal != null || slot.Doll.Mounted != null || Resolve(widget!) != 0)
                    throw new InvalidDataException("Unsupported mirroring was accepted as a list.");
                Console.WriteLine("CX listed app=16,6 rows=4 rejected=1 riders=3 attached=last repeat=stable mute=changed invalid=refused replace=clean clear=clean");
                Update("wear", "");
                expectedField = "target";
                expectedReason = "appearance row unavailable";
                Update("vfx", "");
                Update("vfxmute", "0");
                Present();
                inputs.Disclosed = false;
                inputs.Inventory.Clear();
                inputs.ItemReads = 0;
            }
            finally { _appearance = null; }
            if (NuiModelView.CurrentAppearance != null) throw new InvalidDataException("Leaked appearance table.");
            Update("anim", "");
            var sword = NuiModelTarget.Parse(ItemInputs.Sword);
            if (sword.Kind != TargetKind.Item ||
                !RustHost.NuiItemIconsParseLook(System.Text.Encoding.ASCII.GetBytes(sword.Text), out var parsed))
                throw new InvalidDataException("CX did not recognize the showcase item.");
            var itemRow = inputs.Row((int)parsed.BaseItem);
            var names = new string[3];
            if (!itemRow.Known || NuiModelGuard.ItemModels(checked((byte)itemRow.ModelType), itemRow.ItemClass,
                    parsed.Models, names) != 3 || !names.SequenceEqual(ItemInputs.Parts) ||
                !names.All(name => ObjectFns.ResourcePresent(name)))
                throw new InvalidDataException("Expected three installed sword parts.");
            foreach (string name in names)
            {
                var part = LiveArea.NewNuiModel(name, _factory);
                if (part.IsNull) throw new InvalidDataException("CX could not load " + name);
                ObjectSlots.DestroyRecord(part);
            }
            bool itemLoader = SymbolMap.Require(log, "NUI item model", SymbolMap.ItemLoadModel);
            if (itemLoader || NuiModelTarget.NewItemModel(sword.Text, out nint originalItem) != 0 || originalItem != 0)
                throw new InvalidDataException("Unexpected original-game item access.");
            inputs.Reads = 0;
            Update("lightambient", "#ff0000");
            Update("target", ItemInputs.Sword);
            for (int i = 0; i < 60 && Resolve(widget!) == 0; ++i) Present();
            if (Resolve(widget!) != id || inputs.Reads != 1 || inputs.Opens != 1 || !slot.Rendered ||
                slot.Doll.Item != 0 || slot.Doll.Mounted is not NuiModelView.IPieceViewport mounted)
                throw new InvalidDataException($"No mounted CX item reads={inputs.Reads} opens={inputs.Opens}.");
            var parts = mounted.ItemPieces.ToArray();
            var itemScene = Facade.SceneId(slot.Doll.Scene);
            var itemCamera = Facade.CameraId(slot.Doll.Camera);
            if (parts.Length != 3 || Facade.ObjectId(slot.Doll.Model) != parts[0] ||
                !SceneDb.Scenes.Valid(itemScene) || SceneDb.SceneIsWorld[itemScene.Index] ||
                !SceneDb.Cameras.Valid(itemCamera) || SceneDb.CamScene[itemCamera.Index] != itemScene)
                throw new InvalidDataException("Expected CX's own item scene, camera and three pieces.");
            for (int i = 0; i < parts.Length; i++)
            {
                int at = parts[i].Index;
                if (!SceneDb.Objects.Valid(parts[i]) || SceneDb.ObjModel[at]?.Name != names[i] ||
                    SceneDb.ObjScene[at] != itemScene || (SceneDb.ObjFlags[at] & ObjFlag.Gui) == 0 ||
                    (i == 0 ? !SceneDb.ObjAttachTo[at].IsNull : SceneDb.ObjAttachTo[at] != parts[0]))
                    throw new InvalidDataException("Unexpected mounted CX sword part " + names[i]);
            }
            NuiModelView.CheckItemFrame(slot, parts);
            var itemRed = Present(id);
            Update("lightambient", "#00ff00");
            var itemGreen = Present(id);
            if (Resolve(widget!) != id || inputs.Opens != 1 || !ReferenceEquals(slot.Doll.Mounted, mounted) ||
                !mounted.ItemPieces.SequenceEqual(parts) || slot.Light.Ambient != Vector3.UnitY ||
                itemRed.Red < 8 || itemRed.Red <= itemRed.Green || itemGreen.Green < 8 || itemGreen.Green <= itemGreen.Red)
                throw new InvalidDataException($"Missing CX sword lighting red={itemRed} green={itemGreen}.");
            Console.WriteLine($"CX lit item installed=3 parsed=rust loader=absent attached=2 opens=1 red={itemRed.Red} green={itemGreen.Green}");

            void RefuseItem(string text, string reason, int reads)
            {
                expectedReason = reason;
                expectedRefusal = text;
                Update("target", text);
                if (Resolve(widget!) != 0) throw new InvalidDataException("A refused item exposed its predecessor.");
                Present();
                document!.Tick();
                Present();
                if (Resolve(widget!) != 0 || expectedRefusal != null || inputs.Opens != 1 || inputs.Reads != reads ||
                    parts.Any(part => SceneDb.Objects.Valid(part)) || SceneDb.Cameras.Valid(itemCamera) ||
                    SceneDb.Scenes.Valid(itemScene))
                    throw new InvalidDataException("CX retained or admitted an invalid item " + text);
            }

            RefuseItem(ItemInputs.Sword.Replace("003d", "ffff"),
                "the client has no model 'wswls_b_65535' for base item 1", 2);
            RefuseItem("item:@look:12", "not an @look: string of hex fields", 2);
            RefuseItem(ItemInputs.Sword.Replace("@look:0001", "@look:ffff"),
                "base item 65535 is not in the client's baseitems.2da", 3);
            Console.WriteLine("CX item withdrawal parts=3 camera=gone scene=gone refused=missing,malformed,row image=0");
            const string inventoryTarget = "item:2a";
            var clientId = installedSword.ItemId;
            if (inputs.ItemReads != 0 || clientId != (0x2au | ImageNames.ServerIdBit))
                throw new InvalidDataException("Wrong inventory owner for item model.");
            inputs.Inventory.Add(clientId, installedSword);
            inputs.Disclosed = true;
            if (!ReferenceEquals(NuiItemIcons.Known(document!.Context, clientId), installedSword))
                throw new InvalidDataException("Item record not available to its window.");
            var installedRow = inputs.Row(installedSword.BaseItem);
            string[] installedParts = new string[3];
            if (!installedRow.Known || NuiModelGuard.ItemModels(checked((byte)installedRow.ModelType),
                    installedRow.ItemClass, installedSword.Models, installedParts) != 3 ||
                !installedParts.All(name => ObjectFns.ResourcePresent(name)))
                throw new InvalidDataException("Missing installed inventory sword models " + string.Join(",", installedParts));
            inputs.ItemReads = 0;
            inputs.Reads = 0;
            inputs.Opens = 0;
            inputs.Disclosed = false;
            Update("target", inventoryTarget);
            for (int i = 0; i < 3; ++i) Present();
            document!.Tick();
            if (inputs.ItemReads != 0 || inputs.Opens != 0 || Resolve(widget!) != 0)
                throw new InvalidDataException("An undisclosed item reached the 3D window.");
            int itemEpoch = ServerPolicy.Epoch;
            DbId[] lastParts = [];
            DbId lastScene = default, lastCamera = default;

            void NoPreviousImage()
            {
                if (Resolve(widget!) != 0 || ServerPolicy.Epoch != itemEpoch)
                    throw new InvalidDataException("Stale inventory image or unrelated policy change.");
            }

            void CheckRetired()
            {
                if (lastParts.Any(part => SceneDb.Objects.Valid(part)) ||
                    SceneDb.Cameras.Valid(lastCamera) || SceneDb.Scenes.Valid(lastScene))
                    throw new InvalidDataException("Retired inventory preview still live.");
            }

            void CheckInventoryImage(int admission)
            {
                NoPreviousImage();
                for (int i = 0; i < 60 && Resolve(widget!) == 0; ++i) Present();
                if (Resolve(widget!) != id || inputs.Opens != admission || inputs.Reads != admission ||
                    ServerPolicy.Epoch != itemEpoch || slot.Doll.Mounted is not NuiModelView.IPieceViewport current)
                    throw new InvalidDataException($"CX failed inventory admission {admission} reads={inputs.Reads} opens={inputs.Opens}.");
                if (lastParts.Length != 0) CheckRetired();
                lastParts = current.ItemPieces.ToArray();
                lastScene = Facade.SceneId(slot.Doll.Scene);
                lastCamera = Facade.CameraId(slot.Doll.Camera);
                if (lastParts.Length != installedParts.Length || Facade.ObjectId(slot.Doll.Model) != lastParts[0] ||
                    !SceneDb.Scenes.Valid(lastScene) || !SceneDb.Cameras.Valid(lastCamera) ||
                    SceneDb.CamScene[lastCamera.Index] != lastScene || SceneDb.SceneIsWorld[lastScene.Index])
                    throw new InvalidDataException("Incomplete CX inventory model.");
                for (int i = 0; i < lastParts.Length; ++i)
                    if (!SceneDb.Objects.Valid(lastParts[i]) || SceneDb.ObjModel[lastParts[i].Index]?.Name != installedParts[i] ||
                        SceneDb.ObjScene[lastParts[i].Index] != lastScene ||
                        (i > 0 && SceneDb.ObjAttachTo[lastParts[i].Index] != lastParts[0]))
                        throw new InvalidDataException("Unexpected inventory model part " + installedParts[i]);
                NuiModelView.CheckItemFrame(slot, lastParts);
                var sample = Present(id);
                if (sample.Green < 8 || sample.Green <= sample.Red || inputs.Opens != admission)
                    throw new InvalidDataException("Missing lit inventory image " + sample);
            }

            inputs.Disclosed = true;
            CheckInventoryImage(1);
            var words = Array.ConvertAll(installedSword.Models, value => (int)value);
            var dye = Array.ConvertAll(installedSword.Colors, value => (int)value);
            void PublishItem() => InventoryAppearance.Publish(inputs.Inventory, clientId, installedSword.BaseItem,
                installedSword.Gender, words, dye);
            PublishItem();
            Present();
            if (Resolve(widget!) != id || inputs.Opens != 1 || Facade.ObjectId(slot.Doll.Model) != lastParts[0] ||
                !ReferenceEquals(installedSword, inputs.Inventory[clientId]))
                throw new InvalidDataException("Repeat delivery rebuilt a live sword.");

            dye[0] ^= 1;
            PublishItem();
            CheckInventoryImage(2);
            var priorSword = inputs.Inventory[clientId];
            InventoryAppearance.Publish(inputs.Inventory, clientId, installedSword.BaseItem, -1, [], []);
            NoPreviousImage();
            PublishItem();
            if (ReferenceEquals(priorSword, inputs.Inventory[clientId]))
                throw new InvalidDataException("Inventory reused a withdrawn appearance.");
            CheckInventoryImage(3);
            inputs.Disclosed = false;
            int seen = inputs.ItemReads;
            NoPreviousImage();
            Present();
            NoPreviousImage();
            CheckRetired();
            if (inputs.ItemReads != seen) throw new InvalidDataException("Read an item after withdrawal.");
            inputs.Disclosed = true;
            CheckInventoryImage(4);
            Console.WriteLine("CX item id nw_wswls001 hidden=unread late=lit repeat=stable dye=fresh reuse=fresh withdrawal=clear restored=lit opens=4");
            Update("light", "");
            Update("target", "model:cx_missing_view");
            Present();
            if (Resolve(widget!) != 0) throw new InvalidDataException("Missing model reused a stale image.");
            Update("target", "model:plc_x0_jar");
            for (int i = 0; i < 60 && Resolve(widget!) == 0; ++i) Present();
            if (Resolve(widget!) != id || !slot.Rendered || !SceneDb.Objects.Valid(Facade.ObjectId(slot.Doll.Model)))
                throw new InvalidDataException("CX did not rebuild the named view.");
            scene = Facade.SceneId(slot.Doll.Scene);
            camera = Facade.CameraId(slot.Doll.Camera);
            model = Facade.ObjectId(slot.Doll.Model);
            ItemMenuCheck.Skin(log);
            ItemMenuCheck.Popup(log, document!.Context, () => Present(), menuPx);
            ReleaseOwner();
            Console.WriteLine($"CX window recorder commands={commands} frames=5 rebound=1 atlas released after each owner");
            Console.WriteLine("CX model light binds reached the installed preview through three document owners.");
        }
        finally
        {
            try { widget?.Dispose(); document?.Dispose(); }
            finally { owner?.Dispose(); }
            NuiModelView.ReleaseAreaViews();
            _factory = null;
        }
        if (NuiModelDoll.OfTexture(id) != null || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
            SceneDb.Objects.Valid(model) || objects != SceneDb.Objects.Live || cameras != SceneDb.Cameras.Live ||
            scenes != SceneDb.Scenes.Live || ServerPolicy.HasPrefix("model.jar."))
            throw new InvalidDataException("CX retained the retired preview.");
        Console.WriteLine("CX viewport refused unbound appearance and absent resource, restored model and released all owners");

        static uint Resolve(NuiModelView.StandaloneImage image)
        {
            int texture = image.Resolve(out int w, out int h);
            if (w != 64 || h != 64) throw new InvalidDataException("Bad native image dimensions.");
            return unchecked((uint)texture);
        }

        static NuiModelView.StandaloneImage Load(ServerNuiWindow source, NuiModelView.StandaloneImage? held = null) =>
            NuiModelView.StandaloneImage.Load(source.Context, source.Root.GetProperty("value").GetString()!, held)
                ?? throw new InvalidDataException("Missing native widget image.");

        uint WaitForImage(NuiModelView.StandaloneImage image)
        {
            uint texture = Resolve(image);
            if (texture != 0) throw new InvalidDataException("Premature native widget image.");
            for (int i = 0; i < 60 && texture == 0; i++)
            {
                Present();
                texture = Resolve(image);
            }
            return texture != 0 ? texture : throw new InvalidDataException("Native image did not draw.");
        }

        NuiModelDoll.ModelSlot LoadWidget()
        {
            widget = Load(document!);
            if (!ReferenceEquals(widget, Load(document!, widget)))
                throw new InvalidDataException("The widget was replaced during redraw.");
            RequireRejection(() => NuiFlush.UnbindStandalone(document!.Context));
            uint prior = id;
            id = WaitForImage(widget);
            var current = NuiModelDoll.OfTexture(id) ?? throw new InvalidDataException("Unowned model texture.");
            scene = Facade.SceneId(current.Doll.Scene);
            camera = Facade.CameraId(current.Doll.Camera);
            model = Facade.ObjectId(current.Doll.Model);
            if (prior == id || !current.Rendered || current.Doll.Mounted == null ||
                SceneDb.ObjModel[model.Index]?.Name != "plc_x0_jar" || SceneDb.SceneIsWorld[scene.Index] ||
                SceneDb.CamScene[camera.Index] != scene || SceneDb.ObjScene[model.Index] != scene)
                throw new InvalidDataException("Wrong window-owned scene.");
            return current;
        }

        byte[] PresentArt(uint texture) => PresentRegion(texture, null);

        byte[] PresentRegion(uint texture, Nuklear.NativeImage? region)
        {
            byte[] capture = texture == 0 ? [] : new byte[64 * 64 * 3];
            Present(texture, capture: capture, region: region);
            return capture;
        }

        void CheckModelPointer(NuiModelDoll.ModelSlot current)
        {
            if (!GuiPass.Screen(out int width, out int height))
                throw new InvalidDataException("Missing model input surface.");
            int x = width / 2, y = height / 2;
            Update("drag", "1");
            Update("dragrange", "-45,45");
            Update("zoom", "1,5");
            Present(id, pointer: (x, y, false));
            Present(id, pointer: (x, y, true));
            var before = DbCamera.PosOf(camera);
            if (!NuiImageSpot.PointerOn(current) || !NuiModelView.OnWheel(1))
                throw new InvalidDataException("CX did not find the window model under the pointer.");
            Present(id, pointer: (x, y, true));
            var near = DbCamera.PosOf(camera);
            if (near == before || !NuiImageSpot.PointerOn(current))
                throw new InvalidDataException("CX did not zoom the selected model.");
            NuiModelView.OnPress();
            Present(id, pointer: (x + 16, y, true));
            bool dragging = NuiModelView.AnyDragging();
            var after = DbCamera.PosOf(camera);
            NuiModelView.OnRelease();
            Present(id, pointer: (x, y, false));
            Console.WriteLine($"CX model original spot=True wheel=True camera={before}->{near} drag={dragging} after={after} sdl={CX.Engine.EngineFn.SdlGetMouseState != null}");
            if (dragging || after != near || CX.Engine.EngineFn.SdlGetMouseState != null)
                throw new InvalidDataException("The original model hook acquired a pointer unexpectedly.");

            nint ctx = document!.Context;
            int px = x, reads = 0;
            bool held = false;
            (int X, bool Down) Pointer()
            {
                ++reads;
                return (px, held);
            }
            void Move(int dx, bool down)
            {
                px = x + dx;
                held = down;
                Present(id, pointer: (px, y, held));
            }
            void Begin()
            {
                Move(0, true);
                NuiModelView.OnPress(ctx, Pointer);
                if (!NuiModelView.AnyDragging()) throw new InvalidDataException("Model press was lost.");
            }

            using (var other = NuklearContext.FromEmbeddedFont(log))
                NuiModelView.OnPress(other.Live.Context, Pointer);
            if (reads != 0 || NuiModelView.AnyDragging()) throw new InvalidDataException("Foreign pointer borrowed.");
            NuiModelView.OnPress(ctx, Pointer);
            if (reads != 1 || NuiModelView.AnyDragging()) throw new InvalidDataException("Accepted a released button.");
            Move(108, true);
            NuiModelView.OnPress(ctx, Pointer);
            if (NuiImageSpot.PointerOn(current) || reads != 1 || NuiModelView.AnyDragging())
                throw new InvalidDataException("Accepted a press outside the model.");
            Move(0, false);
            try
            {
                NuiModelView.OnPress(ctx, () => throw new IOException("Pointer refused."));
                throw new InvalidDataException("Missing pointer error.");
            }
            catch (IOException ex) when (ex.Message == "Pointer refused.") { }
            if (NuiModelView.AnyDragging()) throw new InvalidDataException("Failed pointer remained attached.");

            Begin();
            Move(16, true);
            var turned = DbCamera.PosOf(camera);
            Move(80, true);
            var limit = DbCamera.PosOf(camera);
            Move(108, true);
            if (near == turned || turned == limit || DbCamera.PosOf(camera) != limit ||
                !NuiModelView.AnyDragging() || NuiImageSpot.PointerOn(current))
                throw new InvalidDataException($"Model turn or range failed {near} {turned} {limit}.");
            Move(0, false);
            int released = reads;
            Move(0, false);
            if (NuiModelView.AnyDragging() || reads != released || DbCamera.PosOf(camera) != limit)
                throw new InvalidDataException("Button release kept a model pointer.");
            Begin();
            NuiModelView.OnRelease();
            released = reads;
            Move(-16, true);
            if (NuiModelView.AnyDragging() || reads != released || DbCamera.PosOf(camera) != limit)
                throw new InvalidDataException("Cancellation left the model turning.");
            Move(0, false);
            Begin();
            released = reads;
            Update("target", "model:cx_missing_view");
            Present();
            if (NuiModelView.AnyDragging() || reads != released || SceneDb.Cameras.Valid(camera))
                throw new InvalidDataException("A target change retained the old model drag.");
            Update("target", "model:plc_x0_jar");
            if (WaitForImage(widget!) != id || reads != released)
                throw new InvalidDataException("A replacement model inherited the retired pointer.");
            scene = Facade.SceneId(current.Doll.Scene);
            camera = Facade.CameraId(current.Doll.Camera);
            model = Facade.ObjectId(current.Doll.Model);
            Move(0, false);
            Begin();
            ReleaseOwner();
            if (NuiModelView.AnyDragging()) throw new InvalidDataException("Model drag survived window retirement.");
            Console.WriteLine($"CX model input wheel=live drag={turned} limit={limit} outside=tracked release=button,cancel,replace,close foreign=refused error=clean");
        }

        void CheckQueuedRelease((int Ink, int Red, int Green) original)
        {
            using var transient = new ServerNuiWindow(document!.Context, 9, 109, "transient",
                ModelDocument.Replace("@model:jar", "@model:temporary"), OnEvent);
            transient.Update("target", JsonSerializer.SerializeToElement("model:plc_x0_jar"));
            transient.Tick();
            using var image = Load(transient);
            uint other = WaitForImage(image);
            if (other == id || Present(other) != original)
                throw new InvalidDataException("No transient model alongside the original.");
            transient.Update("target", JsonSerializer.SerializeToElement("model:cx_missing_view"));
            transient.Tick();
            bool retired = false;
            _beforeGui = () =>
            {
                if (image.PendingStandin.Length != 64 * 64 || image.PendingStandin.ContainsAnyExcept(0u) ||
                    !NuiModelView.HasPendingStandin(other))
                    throw new InvalidDataException("No pending window upload before GUI flush.");
                image.Dispose();
                transient.Dispose();
                retired = true;
            };
            try
            {
                if (Present(id) != original || !retired || !image.PendingStandin.IsEmpty || Resolve(image) != 0 ||
                    NuiModelView.HasPendingStandin(other) || NuiModelDoll.OfTexture(other) != null)
                    throw new InvalidDataException("An upload outlived the window's texture.");
            }
            finally { _beforeGui = null; }
            Console.WriteLine($"CX retired queued stand-in texture={other} kept={id} before GUI flush.");
        }

        void CheckSibling((int Ink, int Red, int Green) original)
        {
            using var sibling = new ServerNuiWindow(document!.Context, 8, 108, "sibling",
                """{"root":{"type":"image","value":"@model:jar"}}""", OnEvent);
            using var image = Load(sibling);
            uint second = WaitForImage(image);
            var other = NuiModelDoll.OfTexture(second) ?? throw new InvalidDataException("Missing second slot.");
            var otherScene = Facade.SceneId(other.Doll.Scene);
            var otherCamera = Facade.CameraId(other.Doll.Camera);
            var otherModel = Facade.ObjectId(other.Doll.Model);
            if (id == second || otherScene == scene || otherCamera == camera || otherModel == model ||
                !SceneDb.Objects.Valid(otherModel) || Present(second) != original)
                throw new InvalidDataException("Two model widgets shared a scene or drew different output.");
            // The context cannot be detached with either image still in use.
            // Neither window is a card that expires after the inactivity interval.
            RequireRejection(owner!.Dispose);
            if (NuiItemIcons.InputsReleased || owner.Live.Context != document.Context)
                throw new InvalidDataException("Rejected context release detached a live image owner.");
            long seen = Environment.TickCount64;
            Thread.Sleep(checked((int)NuiModelView.LingerMs + 30));
            Present();
            if (!NuiModelView.Lapsed(Environment.TickCount64, seen) || Resolve(image) != second ||
                Resolve(widget!) != id || NuiModelDoll.OfTexture(second) != other ||
                Present(second) != original || Present(id) != original)
                throw new InvalidDataException("A held model window expired as a card.");
            Console.WriteLine("CX rejected live server context release, both lit windows survived card expiry.");
            image.Dispose();
            sibling.Dispose();
            if (Resolve(image) != 0 || NuiModelDoll.OfTexture(second) != null || SceneDb.Scenes.Valid(otherScene) ||
                SceneDb.Cameras.Valid(otherCamera) || SceneDb.Objects.Valid(otherModel) ||
                Resolve(widget!) != id || Present(id) != original)
                throw new InvalidDataException("Closing a sibling image affected the surviving owner.");
            Console.WriteLine("CX two windows held distinct jar textures and scenes, closing one kept the other lit.");
        }

        void OpenOwner(int serial)
        {
            owner = serial == 3 ? NuklearContext.FromServer(log, id => artwork.Disclosed(id) || inputs.Visible(id), () => inputs)
                : NuklearContext.FromServer(log, artwork.Disclosed, null);
            nint ctx = owner.Live.Context;
            var caps = Capabilities.Collect(Product.Version);
            if (caps.Count(p => p == ("cx_cap_nuirender", 1)) != 1 || caps.Count(p => p == ("cx_cap_policy", 1)) != 1)
                throw new InvalidDataException("Missing or repeated CX window capabilities.");
            Console.WriteLine($"CX NUI capabilities owner={serial} record=1 policy=1 item={caps.Count(p => p.Name == "cx_cap_itemicon")} look={caps.Count(p => p.Name == "cx_cap_lookicon")} models={caps.Count(p => p.Name == "cx_cap_modelview")}");
            var models = caps.Where(p => p.Name == "cx_cap_modelview").Select(p => p.Value);
            if (!models.SequenceEqual(serial == 3 ? [9] : Array.Empty<int>()))
                throw new InvalidDataException("Unexpected modelview provider for owner " + serial);
            if (serial == 3) HoverCardCheck.Rebound();
            WindowLookCheck.Gates(ctx, ItemInputs.Helmet, serial == 3);
            if (serial == 1) ServerWindowPolicyCheck.Run(ctx);
            document = new ServerNuiWindow(ctx, serial, serial + 100, "modelview", ModelDocument, OnEvent);
            Update("target", "model:plc_x0_jar");
        }

        void OnEvent(string body, bool close)
        {
            using var message = JsonDocument.Parse(body);
            var reply = message.RootElement;
            var evt = reply.GetProperty("events").EnumerateArray().Single();
            var payload = evt.GetProperty("payload").EnumerateArray().Select(p => p.GetString());
            if (close || expectedRefusal == null || document == null || document.Token != 3 ||
                reply.GetProperty("token").GetInt32() != document.Token ||
                reply.GetProperty("serial").GetInt64() != document.Serial ||
                evt.GetProperty("type").GetString() != "refused" || evt.GetProperty("element").GetString() != "cx" ||
                evt.GetProperty("index").GetInt32() != -1 ||
                !payload.SequenceEqual(["model", "model.jar." + expectedField,
                    expectedRefusal[..Math.Min(PolicyRefusals.MaxValue, expectedRefusal.Length)], expectedReason]))
                throw new InvalidDataException("Unexpected preview event " + body);
            if (expectedRefusal == "app:65535") Console.WriteLine("CX refused the unsupported target back to its owning window.");
            expectedRefusal = null;
        }

        void Update(string key, string value)
        {
            var live = document ?? throw new InvalidOperationException("Missing model document.");
            live.Update(key, JsonSerializer.SerializeToElement(value));
            live.Tick();
            if (!live.HasPolicyBind(key)) throw new InvalidDataException("Unregistered model input " + key);
        }

        void ReleaseOwner()
        {
            if (widget != null)
            {
                widget.Dispose();
                if (Resolve(widget) != 0 || NuiModelDoll.OfTexture(id) != null ||
                    SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) || SceneDb.Objects.Valid(model))
                    throw new InvalidDataException("The released widget kept its slot or scene.");
                widget = null;
            }
            document!.Dispose();
            document = null;
            if (ServerPolicy.HasPrefix("model.jar."))
                throw new InvalidDataException("CX retained the retired document policy.");
            var current = owner ?? throw new InvalidOperationException("Missing window owner.");
            var ctx = current.Live.Context;
            uint atlas = current.Atlas;
            current.Dispose();
            owner = null;
            if (!NuiItemIcons.InputsReleased) throw new InvalidDataException("Leaked window image inputs or scratch.");
            RequireRejection(() => NuiFlush.UnbindStandalone(ctx));
            if (Capabilities.Collect(Product.Version).Any(p => p.Name is "cx_cap_nuirender" or "cx_cap_policy" or "cx_cap_itemicon" or "cx_cap_lookicon") ||
                RustHost.NuiCxArmed || NuiFlush.OwnsStandalone(ctx) || NuiFlush.StandaloneLive || VkTextures.Has(atlas) ||
                NuiFlush.StandaloneCommands != 0 || NuiFlush.StandaloneFrames != 0 || NuiFlush.StandaloneLayers != 0)
                throw new InvalidDataException("CX retained window state or its font atlas.");
        }

        static void RequireRejection(Action action)
        {
            try { action(); }
            catch (InvalidOperationException) { return; }
            throw new InvalidDataException("Accepted an invalid window lifetime.");
        }

        (int Ink, int Red, int Green) Present(uint texture = 0, bool covered = false, byte[]? capture = null,
            Nuklear.NativeImage? region = null, (int X, int Y, bool Down)? pointer = null)
        {
            long previous = vk.Presents;
            frames.Run(FramePhase.Start);
            // The view's name is minted by the normal GUI flush. Keep a real
            // background layer while the requested model has no image.
            long before = NuiFlush.StandaloneCommands;
            if (texture == 0) FrameInputCheck.QueueGui();
            else
            {
                if (owner == null || !NuiFlush.OwnsStandalone(owner.Live.Context) ||
                    !VkTextures.Resident(owner.Atlas) || owner.Queued != 0 ||
                    GuiCapture.LayerN != 0 || GuiCapture.DrawN != 0)
                    throw new InvalidDataException("Unexpected GUI source before native window recording.");
                QueueWindow(owner.Live.Context, texture, region, pointer);
                if (owner.Queued == 0) throw new InvalidDataException("No native window commands queued.");
                if (covered) FrameInputCheck.QueueGui();
            }
            frames.Run(FramePhase.PrePresent);
            if (texture != 0 && ((!covered && (NuiFlush.StandaloneCommands <= before || NuiFlush.StandaloneLayers <= 0)) ||
                owner!.Queued != 0 || !NuiFlush.StandaloneLive))
                throw new InvalidDataException("CX did not record and consume the native window. " + NuiFlush.Stats());
            var sample = texture == 0 || covered ? default : PreviewPixelCheck.Read(log, capture);
            if (!ScreenOwner.Present(window.Handle)) throw new InvalidDataException("CX preview did not present.");
            frames.Run(FramePhase.PostPresent);
            if (vk.Presents != previous + 1 || vk.HostFrameHeld || vk.Faults != 0 || !window.Poll())
                throw new InvalidDataException("CX preview frame ownership failed. " + vk.LastFault);
            return sample;
        }
    }
}
