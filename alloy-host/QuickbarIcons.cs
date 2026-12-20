using System.Numerics;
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
            string[] names = new string[count];
            for (int i = 0; i < count; ++i) names[i] = Text(textures[i]);
            area.SetQuickbarIcon(index, secondary != 0, Text(model), names, new ReadOnlySpan<int>(rows, rowCount));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Primary and secondary models belong to the same slot. The CX object
    // owns every texture handle, including per-part rows on layered armour.
    private readonly DbId[] _quickIcons = new DbId[36 * 2];
    internal int QuickbarIconCount => Array.FindAll(_quickIcons, static id => !id.IsNull).Length;

    internal void SetQuickbarIcon(int index, bool secondary, string model,
        ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        if ((uint)index >= 36 || names.Length > 6 || model.Length > 16 || (model.Length == 0) != names.IsEmpty ||
            (!rows.IsEmpty && rows.Length != names.Length * PltColors.Layers))
            throw new InvalidDataException("Invalid quickbar icon model or layer count.");
        foreach (string name in names)
            if (string.IsNullOrWhiteSpace(name) || name.Length > 16)
                throw new InvalidDataException("Invalid quickbar texture name.");
        foreach (int row in rows)
            if ((uint)row >= PltPalettes.Height) throw new InvalidDataException("Invalid quickbar PLT row.");
        DbId button = QuickbarButton(index);
        if (!SceneDb.Objects.Valid(button) || _quickScene.IsNull || SceneDb.ObjScene[button.Index] != _quickScene)
            throw new InvalidOperationException($"No quickbar button for icon {index}.");

        ref DbId current = ref _quickIcons[2 * index + (secondary ? 1 : 0)];
        if (model.Length == 0)
        {
            if (!current.IsNull) DestroyModelObject(current);
            current = default;
            return;
        }
        DbId icon = PartyControl(model, _quickScene, button, "icon");
        try
        {
            nint shell = Facade.ObjectShell(icon);
            if (secondary)
            {
                // The additional hand is centred eight pixels below and to
                // the right of the primary hook. CX maintains the attachment.
                ObjectSlots.AttachAt(icon, shell, button, SceneDb.ObjAttachPart[icon.Index], SceneDb.AttachTranslate);
                if (TextSlots.SetPositionOffset(icon, new Vector3(8, -8, 0) * TextObjects.UnitPerPixel) == 0)
                    throw new InvalidOperationException("CX refused the secondary hand attachment.");
                DbAnim.ComposeFor(icon);
            }
            ObjectSlots.Shift(icon, shell, shell, Vector3.One, QuickbarIconAlpha(index), false, false, 0);
            for (int i = 0; i < names.Length; ++i)
            {
                var palette = rows.IsEmpty ? default : rows.Slice(i * PltColors.Layers, PltColors.Layers);
                if (ObjectTex.Replace(icon, $"gui_replace{i + 1:00}", names[i], rows: palette,
                        kind: rows.IsEmpty ? TexKind.Plain : TexKind.Plt) <= 0)
                    throw new InvalidDataException($"Missing quickbar layer {i + 1} on {model} for {names[i]}.");
            }
            if (!current.IsNull) DestroyModelObject(current);
            current = icon;
        }
        catch { DestroyModelObject(icon); throw; }
    }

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

    internal void ClearQuickbarIcons()
    {
        for (int i = 0; i < _quickIcons.Length; ++i)
        {
            if (!_quickIcons[i].IsNull) DestroyModelObject(_quickIcons[i]);
            _quickIcons[i] = default;
        }
    }
}
