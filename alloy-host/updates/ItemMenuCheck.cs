using System.Text;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Nui;
using CX.Services.NuiItems;
using CX.Services.Radial;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class ItemMenuCheck
{
    // Original Init has no corresponding service teardown. Keep this control
    // isolated from admissions and let the process exit after the observation.
    internal static void Control(ExtenderLog log, nint context, Action present)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_CHECK_MENU_CONTROL") != "1") return;
        if (!NuiFlush.OwnsStandalone(context) || ItemMenuService.MenuWindow != null || !TextRig.Ready)
            throw new InvalidDataException("Unexpected original menu owner.");
        using var publisher = new PlayerItemIcons([]);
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
        bool found = NuiSkinFontLoad.Read(font, NuiSkinFontLoad.TtfResType, out _, out string? reason, out _);
        float loaded = NuiSkinFontLoad.Ensure(log);
        Console.WriteLine($"CX menu source skin={skin.Length} font={font} ttf={data.Length} px={px} native=matched read={found} ensure={loaded} why={reason}");
        if (found || loaded != 0) throw new InvalidDataException("Review original menu font availability.");

        static void Open()
        {
            ItemMenuService.OnPointer(120, 64);
            if (ServerPolicy.Apply("menu.open=pointer\nmenu.row.1=inspect;Inspect;is_light;1") != 2)
                throw new InvalidDataException("CX refused the original menu policy.");
        }

        var before = UiHost.Windows.ToArray();
        ItemMenuPolicy.Init();
        var factory = ItemMenuService.NewWindow();
        try
        {
            Open();
            present();
            if (!ItemMenuService.IsOpen || factory.SuppressChords || ItemMenuService.MenuWindow != null)
                throw new InvalidDataException("Review the owner supplied by NewWindow.");
            Console.WriteLine("CX menu factory cascade=open modal=false owner=none");
            ItemMenuPolicy.Release("");
            present();
            if (ItemMenuService.IsOpen) throw new InvalidDataException("Factory menu failed to close.");
        }
        finally { UiHost.Unregister(factory); }

        ItemMenuService.Init(log);
        var window = ItemMenuService.MenuWindow ?? throw new InvalidDataException("Original menu absent.");
        Open();
        present();
        var layer = UiHostService.Windows(window.DrawBand);
        var commands = layer.Cmds.AsSpan(0, layer.CmdN).ToArray();
        if (!ItemMenuService.IsOpen || !window.SuppressChords || !UiHost.Windows.Contains(window) ||
            !commands.Any(c => c.Kind == UiDrawKind.Text) || commands.Any(c => c.Kind == UiDrawKind.Icon))
            throw new InvalidDataException($"Unexpected original popup open={ItemMenuService.IsOpen} modal={window.SuppressChords} cmds={string.Join(',', commands.Select(c => c.Kind))}.");
        UiHost.Unregister(window);
        bool announced = Capabilities.Collect(Product.Version).Contains(("cx_cap_menu", 1));
        Console.WriteLine($"CX menu original attached={UiHost.Windows.Contains(window)} retained={ItemMenuService.MenuWindow == window} open={ItemMenuService.IsOpen} cap={announced} text=live icon=absent");
        if (!before.SequenceEqual(UiHost.Windows) || !ItemMenuService.IsOpen ||
            ItemMenuService.MenuWindow != window || !announced)
            throw new InvalidDataException("Review original CX menu release.");
    }
}
