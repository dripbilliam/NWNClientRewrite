using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int QuickbarIcon(int generation, long owner, long view, int index, int secondary,
        byte* model, byte** textures, int count, int* rows, int rowCount)
    {
        try
        {
            var area = QuickbarArea(generation, owner, view);
            if ((uint)secondary > 1 || (uint)count > 6 || (count > 0 && textures == null) ||
                (rowCount != 0 && (rows == null || rowCount != count * PltColors.Layers)))
                throw new InvalidDataException("Invalid quickbar texture or palette input.");
            area.SetQuickbarIcon(index, secondary != 0, Text(model), QuickTextures(textures, count), new ReadOnlySpan<int>(rows, rowCount));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static string[] QuickTextures(byte** textures, int count)
    {
        var names = new string[count];
        for (int i = 0; i < count; ++i) names[i] = Text(textures[i]);
        return names;
    }

    [UnmanagedCallersOnly]
    public static int QuickbarItem(int generation, long owner, long view, int index, uint item, uint other, int param,
        int baseItem, int* types, int* subtypes, int propertyCount,
        byte* model, byte** textures, int count, int* rows, int rowCount)
    {
        try
        {
            var area = QuickbarArea(generation, owner, view);
            if (propertyCount < 0 || propertyCount > 0 && (types == null || subtypes == null) ||
                count is < 1 or > 6 || textures == null || rowCount != 0 && (rows == null || rowCount != count * PltColors.Layers))
                throw new InvalidDataException("Invalid stock quickbar item inputs.");
            area.SetQuickbarItem(index, item, other, param, baseItem, new(types, propertyCount), new(subtypes, propertyCount),
                Text(model), QuickTextures(textures, count), new(rows, rowCount));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Primary and secondary models belong to the same slot. The CX object
    // owns every texture handle, including per-part rows on layered armour.
    internal readonly StockQuickbarIcons StockIcons = new(PartyControl);
    private DbId[] _quickIcons => StockIcons.Handles;
    internal int QuickbarIconCount => Array.FindAll(_quickIcons, static id => !id.IsNull).Length;

    internal void SetQuickbarIcon(int index, bool secondary, string model,
        ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
        => StockIcons.Set(_quickScene, QuickbarButton(index), QuickbarIconAlpha(index), index, secondary, model, names, rows);

    internal void SetQuickbarItem(int index, uint item, uint other, int param, int baseItem,
        ReadOnlySpan<int> types, ReadOnlySpan<int> subtypes, string model, string[] names, ReadOnlySpan<int> rows)
        => StockIcons.SetItem(_quickScene, QuickbarButton(index), QuickbarIconAlpha(index), index, item, other, param,
            baseItem, types, subtypes, model, names, rows);

    internal void CheckQuickbarIcons()
    {
        for (int slot = 0; slot < _quickIcons.Length; ++slot)
        {
            DbId icon = _quickIcons[slot];
            if (icon.IsNull) continue;
            int o = icon.Index;
            if (!SceneDb.Objects.Valid(icon) || SceneDb.ObjScene[o] != _quickScene ||
                SceneDb.ObjAttachTo[o] != QuickbarButton(slot / 2))
                throw new InvalidOperationException($"Quickbar icon detached from slot {slot / 2}.");
            int first = SceneDb.ObjPartFirst[o], found = 0;
            for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
            {
                if (SceneDb.PartTexId[p * 4] == 0) continue;
                var texture = SceneDb.PartTex(p, 0);
                TexRegistry.ExpectKind(texture, SceneDb.PartPltOwn[p] ? TexKind.Plt : TexKind.Plain);
                if (!TexRegistry.Resident(texture))
                    throw new InvalidDataException($"Missing quickbar texture {TexRegistry.ResrefOf(texture)} at {slot / 2}.");
                ++found;
            }
            if (found == 0) throw new InvalidDataException($"Unbound quickbar icon at {slot / 2}.");
        }
    }

    internal object QuickbarIconStats()
    {
        int layers = 0, palettes = 0, secondary = 0;
        for (int slot = 0; slot < _quickIcons.Length; ++slot)
        {
            DbId icon = _quickIcons[slot];
            if (icon.IsNull) continue;
            secondary += slot & 1;
            int first = SceneDb.ObjPartFirst[icon.Index];
            for (int p = first; p < first + SceneDb.ObjPartCount[icon.Index]; ++p)
            {
                if (SceneDb.PartTexId[p * 4] == 0) continue;
                ++layers;
                if (SceneDb.PartPltOwn[p]) ++palettes;
            }
        }
        return new { count = QuickbarIconCount, layers, palettes, secondary };
    }

    internal void ClearQuickbarIcons() => StockIcons.Clear();
}
