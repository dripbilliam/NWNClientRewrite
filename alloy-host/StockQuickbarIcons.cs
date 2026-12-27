using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Services.Quickbar;

namespace NWNAnalog.AlloyHost;

// The stock panel supplies the real button attachment and the two model
// positions used by SetButtonItem. CX reads the assignment and decides
// whether the primary position gets a spell background.
internal sealed class StockQuickbarIcons(Func<string, DbId, DbId, string?, DbId> create)
{
    internal readonly DbId[] Handles = new DbId[QuickbarNative.Buttons * 2];
    internal readonly QuickbarSpellRows Spells = new();

    internal void SetItem(DbId scene, DbId button, float alpha, int index, uint item, uint other, int param,
        int baseItem, ReadOnlySpan<int> types, ReadOnlySpan<int> subtypes, string model,
        ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        if ((uint)index >= QuickbarNative.Buttons || !QuickbarNative.HasItem(item) || names.IsEmpty || Spells.SpellCount == 0)
            throw new InvalidDataException("Missing stock quickbar item or spell rows.");
        Spells.SetProperties(item, baseItem, types, subtypes);
        string spell;
        try { spell = QuickbarNative.ItemSpellIcon(item, other, param, index, Spells); }
        finally { Spells.RemoveItem(item); }
        if (spell.Length == 0)
        {
            Set(scene, button, alpha, index, false, model, names, rows);
            Set(scene, button, alpha, index, true, "", [], []);
        }
        else
        {
            Set(scene, button, alpha, index, false, "gui_icon_0x0l", [spell], []);
            Set(scene, button, alpha, index, true, model, names, rows);
        }
    }

    internal void Set(DbId scene, DbId button, float alpha, int index, bool secondary, string model,
        ReadOnlySpan<string> names, ReadOnlySpan<int> rows)
    {
        if ((uint)index >= QuickbarNative.Buttons || names.Length > 6 || model.Length > 16 || (model.Length == 0) != names.IsEmpty ||
            (!rows.IsEmpty && rows.Length != names.Length * PltColors.Layers))
            throw new InvalidDataException("Invalid quickbar icon model or layer count.");
        foreach (string name in names)
            if (string.IsNullOrWhiteSpace(name) || name.Length > 16)
                throw new InvalidDataException("Invalid quickbar texture name.");
        foreach (int row in rows)
            if ((uint)row >= PltPalettes.Height) throw new InvalidDataException("Invalid quickbar PLT row.");
        if (!SceneDb.Objects.Valid(button) || scene.IsNull || SceneDb.ObjScene[button.Index] != scene)
            throw new InvalidOperationException($"No quickbar button for icon {index}.");

        ref DbId current = ref Handles[2 * index + (secondary ? 1 : 0)];
        if (model.Length == 0)
        {
            if (!current.IsNull) Destroy(current);
            current = default;
            return;
        }
        DbId icon = create(model, scene, button, "icon");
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
            ObjectSlots.Shift(icon, shell, shell, Vector3.One, alpha, false, false, 0);
            for (int i = 0; i < names.Length; ++i)
            {
                var palette = rows.IsEmpty ? default : rows.Slice(i * PltColors.Layers, PltColors.Layers);
                if (ObjectTex.Replace(icon, $"gui_replace{i + 1:00}", names[i], rows: palette,
                        kind: rows.IsEmpty ? TexKind.Plain : TexKind.Plt) <= 0)
                    throw new InvalidDataException($"Missing quickbar layer {i + 1} on {model} for {names[i]}.");
            }
            if (!current.IsNull) Destroy(current);
            current = icon;
        }
        catch { Destroy(icon); throw; }
    }

    private static void Destroy(DbId icon)
    {
        if (!SceneDb.Objects.Valid(icon)) throw new InvalidOperationException("Stale stock quickbar icon.");
        ObjectSlots.DestroyRecord(icon);
    }

    internal void Clear()
    {
        Spells.ReleaseSpellRows();
        for (int i = 0; i < Handles.Length; ++i)
        {
            if (!Handles[i].IsNull) Destroy(Handles[i]);
            Handles[i] = default;
        }
    }
}