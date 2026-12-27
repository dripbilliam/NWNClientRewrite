#if NWNANALOG_STANDALONE
using System.Text;
using CX.Alloy.Db;
using CX.Services.Radial;

namespace CX.Services.Nui;

internal static unsafe partial class NuiItemIcons
{
    private static StandaloneImage? LoadLook(string key, StandaloneImage? held)
    {
        if (_looks == null) return null;
        if (held != null && held.MatchesLook(key)) return held;
        Look look;
        if (key.Contains('\0') || !Ascii.IsValid(key) || !ParseLookText(key, &look)) return null;
        return LoadLook(key, look, _looks());
    }

    private static StandaloneImage? LoadLook(string key, Look look, ILookInput input)
    {
        IconSource? Create()
        {
            var icon = input.Make((int)look.BaseItem, look.Gender, look.VisualEffect,
                look.Models, look.Colors, look.PartColors);
            if (icon != null) ItemArtwork.ValidateSource(icon.Kind, icon.Names, icon.Rows);
            return icon;
        }

        byte* name = stackalloc byte[RefLen + 1];
        _ref = name;
        try
        {
            if (!PrepareLook(look, out ushort type, out var source, input.Row((int)look.BaseItem), Create))
                return null;
            TexRegistry.CheckCatalogAccess();
            return new StandaloneImage(source, type, key);
        }
        finally { _ref = null; _b64Len = 0; }
    }
}
#endif