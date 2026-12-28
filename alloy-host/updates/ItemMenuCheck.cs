using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Hotkeys;
using CX.Services.Nui;
using CX.Services.NuiItems;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Ui
{
    // ReleaseFace drops the owner immediately. Its glyphs may persist until the next bake.
    public static unsafe partial class TextRig
    {
        internal static bool MenuFaceHeld
        {
            get
            {
                lock (_bakeLock)
                    return _holders.Any(pair => pair.Key.Typeface == NuiSkinFontLoad.FaceName &&
                        pair.Value.Contains("itemmenu"));
            }
        }
    }
}

namespace CX.Services.NuiItems
{
    internal static partial class ItemMenuService
    {
        internal static (GlyphAtlas? Atlas, float Asked) FaceObservation => (_s.Atlas, _s.FaceAsked);
    }
}

namespace NWNAnalog.Upgrade
{
    internal static class ItemMenuCheck
    {
        internal static void Skin(ExtenderLog log)
        {
            using var handles = new TexLoadRead.Handles();
            byte[] Read(string name, ushort type)
            {
                var bytes = TexRegistry.ReadResourceBytes(name, type, out string? why)
                    ?? throw new InvalidDataException($"Missing installed {name} {why}");
                var location = TexRegistry.TextureFiles!.LocateTexture(name, type);
                TexRegistry.CheckCatalogAccess();
                if (location.Kind != TexLoadRead.KindBif || !handles.Read(location, out var native, out why) ||
                    !native.SequenceEqual(bytes)) throw new InvalidDataException($"Missing CX file {name} {why}");
                return bytes;
            }
            var skin = Read("nui_skin", 2076);
            if (!NuiSkinFont.Parse(Encoding.UTF8.GetString(skin), out string font, out float px))
                throw new InvalidDataException("No default font in the retail skin.");
            var data = Read(font, NuiSkinFontLoad.TtfResType);
            if (!NuiSkinFontLoad.Read(font, NuiSkinFontLoad.TtfResType, out var actual, out string? reason, out var source) ||
                source != FontSource.Game || !data.AsSpan().SequenceEqual(actual))
                throw new InvalidDataException($"CX menu font read failed {source} {reason}.");
            // The table kind of a HAK and a loose resource differs from the file
            // kind the bitmap font reader must receive.
            foreach (var (name, expected) in new[] { ("locarchive", FontSource.Server), ("loc_alias", FontSource.Loose) })
            {
                var location = TexRegistry.TextureFiles!.LocateTexture(name, 2033);
                TexRegistry.CheckCatalogAccess();
                if (!NuiSkinFontLoad.Read(name, 2033, out var raw, out reason, out source) || source != expected ||
                    !handles.Read(location, out var native, out reason) || !native.SequenceEqual(raw))
                    throw new InvalidDataException($"CX menu source {name} resolved as {source} {reason}.");
            }
            if (NuiSkinFontLoad.Read("locmissing", 2076, out var missing, out _, out _) || missing != null)
                throw new InvalidDataException("Absent menu resource unexpectedly resolved.");
            if (FontRegistry.Effective(NuiSkinFontLoad.FaceName) == NuiSkinFontLoad.FaceName)
                throw new InvalidDataException("Unexpected menu face before first request.");
            try
            {
                if (NuiSkinFontLoad.Ensure(log) != px || NuiSkinFontLoad.Ensure(log) != px ||
                    FontRegistry.Effective(NuiSkinFontLoad.FaceName) != NuiSkinFontLoad.FaceName ||
                    !data.AsSpan().SequenceEqual(FontRegistry.Bytes(NuiSkinFontLoad.FaceName)))
                    throw new InvalidDataException("The CX menu skin did not declare its installed font.");
            }
            finally
            {
                FontRegistry.Undeclare(NuiSkinFontLoad.FaceName);
                NuiSkinFontLoad.Reset();
            }
            if (FontRegistry.Effective(NuiSkinFontLoad.FaceName) == NuiSkinFontLoad.FaceName)
                throw new InvalidDataException("The menu font outlived its owner.");
            Console.WriteLine($"CX menu source skin={skin.Length} font={font} ttf={data.Length} px={px} native=matched sources=game,server,loose missing=refused declaration=released");
        }

        internal static void Popup(ExtenderLog log, nint context, Action present, float size)
        {
            var before = UiHost.Windows.ToArray();
            var events = new List<(byte Minor, string Body)>();
            var menu = ItemMenuPolicy.Menu;
            const int x = 128, y = 74;
            const string face = NuiSkinFontLoad.FaceName;
            var master = NuiKnobs.Enabled.Changed;
            if (!NuiFlush.OwnsStandalone(context) || !TextRig.Ready || ItemArtwork.Standalone ||
                UiHost.HasPointerGrab || ServerWindowTextures.HasWindowImages(context))
                throw new InvalidDataException("Unexpected menu input owners.");

            HotkeyServerLinkService.StartStandalone(log, (minor, text) => events.Add((minor, text)));
            try
            {
                Reject(() => ItemMenuService.StartStandalone(0, log));
                PlayerItemIcons? publisher = null;
                ItemMenuService.StartStandalone(context, log);
                try
                {
                    Reject(() => ItemMenuService.StartStandalone(context, log));
                    Reject(() => ItemMenuService.ShowStandalone(context));
                    Reject(() => ItemMenuService.HideStandalone(0));
                    Reject(() => ItemMenuService.StopStandalone(0));
                    Reject(() => NuiFlush.UnbindStandalone(context));
                    Send("P6Gmenu.rowheight=26\nmenu.look=#101020;;;;;;\nmenu.layout=2;3;1;4;3"u8);
                    Open();
                    if (ItemMenuService.MenuWindow != null || menu.Look.RowHeight != 26 ||
                        menu.Look.Layout == null || menu.Look.Fill == null || !before.SequenceEqual(UiHost.Windows))
                        throw new InvalidDataException("Missing server policy before the visible area.");

                    publisher = new PlayerItemIcons([]);
                    ItemMenuService.ShowStandalone(context);
                    ItemMenuService.ShowStandalone(context);
                    var window = UiHost.Windows.Except(before).Single();
                    Draw(window);
                    using var input = System.Text.Json.JsonDocument.Parse(
                        File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
                    var keys = input.RootElement.GetProperty("inventoryKeys");
                    var actualKeys = new CascadeMenu.NavigationKeys(keys[1].GetUInt32(), keys[6].GetUInt32(), keys[0].GetUInt32());
                    foreach (uint key in new[] { actualKeys.Escape, actualKeys.Enter, actualKeys.KeypadEnter })
                    {
                        if (!UiHost.DispatchMouseMotion(x, y, captureOnly: true) ||
                            UiHost.DispatchKeyPumpSwallow(keys[5].GetUInt32(), 0) || events.Count != 0 ||
                            !UiHost.DispatchKeyPumpSwallow(key, 0))
                            throw new InvalidDataException($"Incorrect modal key dispatch for {key}.");
                        Closed(key == actualKeys.Escape ? "menu;" : "menu;inspect");
                        Open();
                        Draw(window);
                    }
                    Console.WriteLine($"CX menu keys bound={actualKeys.Escape},{actualKeys.Enter},{actualKeys.KeypadEnter} dismiss=1 picks=2 unrelated=passed");
                    if (UiHost.DispatchMouseButton(false, 3, x, y, captureOnly: true))
                        throw new InvalidDataException("The popup took the opening NUI release.");
                    Press();
                    if (!UiHost.DispatchMouseButton(false, 1, x, y))
                        throw new InvalidDataException("The popup missed the pick release.");
                    Closed("menu;inspect");

                    // An opaque id can occupy the whole policy value apart from
                    // the delimiter and label. The event also carries "menu;".
                    string opaque = "row\t" + new string('x', ServerPolicy.MaxValueBytes - 6);
                    ItemMenuService.OnPointer(120, 64);
                    Send(Encoding.ASCII.GetBytes("P6Gmenu.open=pointer\nmenu.row.1=" + opaque + ";A"));
                    present();
                    if (menu.Rows().Single().Id != opaque || UiHost.HitTest(x, y) != window)
                        throw new InvalidDataException("CX lost the full policy id.");
                    Press();
                    if (!UiHost.DispatchMouseButton(false, 1, x, y))
                        throw new InvalidDataException("CX lost the opaque menu selection.");
                    present();
                    if (events.Count != 1 || events[0] != (ServerPolicy.EventMinor, "menu;" + opaque))
                        throw new InvalidDataException("CX changed the menu event.");
                    File.WriteAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS") + ".menu-event",
                        Encoding.ASCII.GetBytes(events[0].Body));
                    events.Clear();
                    Closed(null);
                    Open();
                    Draw(window);
                    if (!UiHost.DispatchMouseButton(true, 1, 5, 5, captureOnly: true))
                        throw new InvalidDataException("Click away passed through the menu.");
                    UiHost.DispatchMouseButton(false, 1, 5, 5);
                    Closed("menu;");

                    Open();
                    Draw(window);
                    Send("P6Gmenu.open="u8);
                    present();
                    Closed(null);

                    Open();
                    Draw(window);
                    Press();
                    ItemMenuService.HideStandalone(context);
                    ItemMenuService.HideStandalone(context);
                    Detached();
                    if (!menu.Open || menu.RowCount != 1 || menu.Look.RowHeight != 26 ||
                        !Capabilities.Collect(Product.Version).Contains(("cx_cap_menu", 1)))
                        throw new InvalidDataException("Suspension retired the server declaration.");
                    ItemMenuService.ShowStandalone(context);
                    var resumed = UiHost.Windows.Except(before).Single();
                    if (resumed == window) throw new InvalidDataException("Stale menu owner.");
                    Draw(resumed);
                    var prior = ItemMenuService.FaceObservation;
                    float font = TextRig.BakedPx;
                    int epoch = TextRig.AtlasEpoch;
                    try
                    {
                        if (!TextRig.SetFont(font + 1) || epoch == TextRig.AtlasEpoch)
                            throw new InvalidDataException("The CX sheet did not rebake.");
                        Draw(resumed);
                        if (prior.Atlas == ItemMenuService.FaceObservation.Atlas || !TextRig.MenuFaceHeld ||
                            !TextRig.Asks(face, size))
                            throw new InvalidDataException("The menu missed a rebake after suspension.");
                    }
                    finally
                    {
                        if (!TextRig.SetFont(font)) throw new InvalidDataException("Unable to restore the UI face.");
                    }
                    Draw(resumed);
                    if (!UiHost.DispatchKeyPumpSwallow(actualKeys.Escape, 0))
                        throw new InvalidDataException("The restored popup lost its navigation input.");
                    Closed("menu;");
                    Open();
                    Draw(resumed);
                    Press();
                }
                finally
                {
                    try { ItemMenuService.StopStandalone(context); }
                    finally { publisher?.Dispose(); }
                }
                Detached();
                Reject(() => ItemMenuService.StopStandalone(context));
                if (menu.Open || menu.RowCount != 0 || menu.Look.RowHeight != 0 || menu.Look.Layout != null ||
                    menu.Look.Fill != null || NuiKnobs.Enabled.Changed != master ||
                    Capabilities.Collect(Product.Version).Any(p => p.Name == "cx_cap_menu") ||
                    ServerPolicy.Report().Contains(menu.Report(), StringComparison.Ordinal))
                    throw new InvalidDataException("Menu survived disconnect.");
            }
            finally { HotkeyServerLinkService.StopStandalone(); }
            Console.WriteLine("CX menu popup icon=is_light face=nuiskin rebake=live pick=inspect away=empty server=silent suspension=retained grab=retired disconnect=clean");

            static void Send(ReadOnlySpan<byte> data)
            {
                if (!HotkeyServerLinkService.ReceiveStandalone(data))
                    throw new InvalidDataException("CX refused the menu message.");
            }

            void Open()
            {
                ItemMenuService.OnPointer(120, 64);
                Send("P6Gmenu.open=pointer\nmenu.row.1=inspect;Inspect;is_light;1"u8);
                var row = menu.Rows().Single();
                if (!menu.Open || !menu.AtPointer || row.Id != "inspect" || row.Label != "Inspect" ||
                    row.Icon != "is_light" || !row.Enabled)
                    throw new InvalidDataException("CX lost the server row.");
            }

            void Draw(Window window)
            {
                var layer = UiHostService.Windows(window.DrawBand);
                var original = window.DrawContent;
                int start = -1, finish = -1;
                void Begin() => start = layer.VertN / VertexBatch.Floats;
                int id = 0, width = 0, height = 0;
                void End()
                {
                    finish = layer.VertN / VertexBatch.Floats;
                    // The Vulkan bracket can remint the sampler name before Present returns.
                    // Observe the registry at recording time and leave the menu as sole owner.
                    using var observer = new ServerWindowTextures();
                    id = observer.Use(context, "is_light", out width, out height);
                }
                for (int i = 0; i < 90; i++)
                {
                    start = finish = -1;
                    window.DrawContent = (Action)Begin + original + End;
                    try { present(); }
                    finally { window.DrawContent = original; }
                    var observed = ItemMenuService.FaceObservation;
                    // An earlier server window can already have made and
                    // released the first request on this very same sheet.
                    if (size == 0) size = observed.Asked;
                    if (observed.Asked != 0 && size != observed.Asked)
                        throw new InvalidDataException($"Menu font request changed from {size} to {observed.Asked}.");
                    // CX borrows a still-baked face after a close until the next rebake.
                    // Once the sheet changes, the menu must request its current face again.
                    bool requested = observed.Asked != 0;
                    if (!ItemMenuService.IsOpen || ItemMenuService.MenuWindow != window || !window.SuppressChords ||
                        window.Layer != UiLayer.Popup || !window.AboveScreenFade || UiHost.HitTest(x, y) != window ||
                        FontRegistry.Effective(face) != face || size <= 0 || observed.Atlas == null ||
                        observed.Atlas != TextRig.BakedFace(face, size) || requested != TextRig.MenuFaceHeld ||
                        requested != TextRig.Asks(face, size))
                        throw new InvalidDataException($"Lost popup open={ItemMenuService.IsOpen} hit={UiHost.HitTest(x, y) == window} face={FontRegistry.Effective(face)} held={TextRig.MenuFaceHeld}.");
                    if (start < 0 || finish <= start)
                        throw new InvalidDataException($"Popup did not paint {start}..{finish}.");
                    var commands = layer.Cmds.AsSpan(0, layer.CmdN).ToArray()
                        .Where(c => c.First < finish && c.First + c.Count > start).ToArray();
                    if (!commands.Any(c => c.Kind == UiDrawKind.Icon)) continue;
                    if (!ServerWindowTextures.HasWindowImages(context) || id == 0 || width != 32 || height != 32 ||
                        commands.Count(c => c.Kind == UiDrawKind.Icon && c.Tex == (uint)id && c.Count == 6) != 1 ||
                        !commands.Any(c => c.Kind == UiDrawKind.Text))
                        throw new InvalidDataException($"Menu expected {id} {width}x{height} at {start}..{finish}, got {string.Join(',', commands.Select(c => $"{c.Kind}/{c.Tex}/{c.First}+{c.Count}"))}.");
                    return;
                }
                throw new InvalidDataException("No native menu icon.");
            }

            static void Press()
            {
                if (!UiHost.DispatchMouseMotion(x, y, captureOnly: true) ||
                    !UiHost.DispatchMouseButton(true, 1, x, y, captureOnly: true) || !UiHost.HasPointerGrab)
                    throw new InvalidDataException("The menu missed the press.");
            }

            void Closed(string? wire)
            {
                if (wire != null) present();
                if (ItemMenuService.IsOpen || menu.Open || menu.RowCount != 0 || UiHost.HasPointerGrab ||
                    ServerWindowTextures.HasWindowImages(context) || ItemMenuService.MenuWindow?.SuppressChords != false ||
                    (wire == null ? events.Count != 0 : !events.SequenceEqual([(ServerPolicy.EventMinor, wire)])))
                    throw new InvalidDataException($"Popup close failed open={menu.Open} grab={UiHost.HasPointerGrab} events={string.Join(',', events)}.");
                events.Clear();
            }

            void Detached()
            {
                if (!before.SequenceEqual(UiHost.Windows) || ItemMenuService.MenuWindow != null ||
                    ItemMenuService.IsOpen || UiHost.HasPointerGrab || events.Count != 0 ||
                    FontRegistry.Effective(face) == face || TextRig.MenuFaceHeld || ServerWindowTextures.HasWindowImages(context))
                    throw new InvalidDataException("CX retained or acted on a detached popup.");
            }

            static void Reject(Action action)
            {
                try { action(); }
                catch (InvalidOperationException) { return; }
                throw new InvalidDataException("Stale item menu accepted.");
            }
        }
    }
}
