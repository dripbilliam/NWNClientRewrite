using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int SheetCharacter(int generation, int view, byte* portrait, byte* levelCaption)
    {
        try { SheetArea(generation, view).AddSheetCharacter(Text(portrait), Text(levelCaption)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int SheetField(int generation, int view, byte* hook, byte* text, float r, float g, float b)
    {
        try { SheetArea(generation, view).AddSheetField(Text(hook), Text(text), r, g, b); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private static readonly string[] SheetAbilities = ["str", "dex", "con", "int", "wis", "cha"];
    private static readonly HashSet<string> SheetFieldNames = new(StringComparer.Ordinal)
    {
        "racealignclass", "lstrength", "ldexterity", "lconstitution", "lintelligence", "lwisdom", "lcharisma",
        "strstat", "strmod", "dexstat", "dexmod", "constat", "conmod", "intstat", "intmod",
        "wisstat", "wismod", "chastat", "chamod", "armorclass", "hitpoints", "lac", "lhp", "experience", "nextlevel"
    };

    private DbId _sheetCharacter, _sheetLevel, _sheetLevelCaption;
    private readonly DbId[] _sheetIcons = new DbId[SheetAbilities.Length];
    private readonly Dictionary<string, DbId> _sheetFields = new(StringComparer.Ordinal);
    private string _sheetPortrait = "";

    private static int SheetPart(DbId obj, string name)
    {
        int part = DbAnim.PartByName(obj, name);
        if (part < 0 || SceneDb.PartObj[part] != obj)
            throw new InvalidDataException($"Missing character sheet part {name}.");
        return part;
    }

    private static string SheetImage(int part) => SceneDb.PartTexId[part * 4] == 0
        ? "" : TexRegistry.ResrefOf(SceneDb.PartTex(part, 0));

    private object? SheetStatistics()
    {
        if (_sheetCharacter.IsNull) return null;
        int picture = SheetPart(_sheetCharacter, "plane85");
        return new
        {
            page = _sheetCharacter.Value, parent = SceneDb.ObjAttachTo[_sheetCharacter.Index].Value,
            model = SceneDb.ObjModel[_sheetCharacter.Index]?.Name,
            portrait = SheetImage(picture), portraitPart = picture, portraitRecipe = SceneDb.PartRecipe[picture],
            icons = _sheetIcons.Select((id, i) =>
            {
                int part = SheetPart(id, "icon");
                return new
                {
                    hook = SheetAbilities[i] + "icon", button = id.Value, parent = SceneDb.ObjAttachTo[id.Index].Value,
                    model = SceneDb.ObjModel[id.Index]?.Name, icon = SheetImage(part), recipe = SceneDb.PartRecipe[part]
                };
            }).ToArray(),
            fields = _sheetFields.Select(row =>
            {
                TextDoc doc = TextObjects.Of(row.Value)!;
                return new
                {
                    hook = row.Key, @object = row.Value.Value, text = PanelTextString(EditSelect.Joined(doc)),
                    vertices = doc.QuadVerts, color = doc.Colours[..3]
                };
            }).ToArray(),
            level = _sheetLevel.IsNull ? null : new
            {
                button = _sheetLevel.Value, parent = SceneDb.ObjAttachTo[_sheetLevel.Index].Value,
                model = SceneDb.ObjModel[_sheetLevel.Index]?.Name, clip = DbAnim.CurrentAnimation(_sheetLevel),
                caption = CompassCaption(TextObjects.Of(_sheetLevelCaption)!), vertices = TextObjects.Of(_sheetLevelCaption)!.QuadVerts
            }
        };
    }

    internal void AddSheetCharacter(string portrait, string levelCaption)
    {
        if (_sheetPlaced || !_sheetCharacter.IsNull || portrait.Length > 16 || !System.Text.Ascii.IsValid(portrait) ||
            portrait.Length > 0 && string.IsNullOrWhiteSpace(portrait))
            throw new InvalidDataException("Invalid or duplicate character statistics page.");
        try
        {
            _sheetCharacter = PartyControl("pnl_chrsht_char", _sheetScene, _sheetPanel, "pages");
            // Every admission is a new subject view. With no disclosed portrait,
            // leave the original plane without any per-instance override.
            if (portrait.Length != 0 && ObjectTex.Replace(_sheetCharacter, "gui_replace01", portrait, kind: TexKind.Plain) != 1)
                throw new InvalidDataException($"CX refused the character portrait {portrait}.");
            _sheetPortrait = portrait;
            for (int i = 0; i < _sheetIcons.Length; ++i)
            {
                string key = SheetAbilities[i];
                DbId id = _sheetIcons[i] = PartyControl("gui_icon_1x1m", _sheetScene, _sheetCharacter, key + "icon");
                if (ObjectTex.Replace(id, "gui_replace01", "gui_chrsht_" + key, kind: TexKind.Plain) != 1)
                    throw new InvalidDataException($"CX refused the character ability icon {key}.");
            }
            if (levelCaption.Length != 0)
            {
                _sheetLevel = PartyControl("ctl_chrsht_lvlup", _sheetScene, _sheetCharacter, "levelupbutton");
                SetScrollClip(_sheetLevel, "up");
                HitFeed.Fold();
                _sheetLevelCaption = SheetLabel(levelCaption, null, 1, 1, 1);
            }
        }
        catch { ReleaseStatistics(); throw; }
    }

    internal void AddSheetField(string hook, string text, float r, float g, float b)
    {
        if (_sheetPlaced || _sheetCharacter.IsNull || !SheetFieldNames.Contains(hook) || _sheetFields.ContainsKey(hook) ||
            !float.IsFinite(r) || !float.IsFinite(g) || !float.IsFinite(b))
            throw new InvalidDataException($"Invalid or duplicate character field {hook}.");
        _sheetFields.Add(hook, SheetLabel(text, hook, r, g, b));
    }

    private DbId SheetLabel(string value, string? hook, float r, float g, float b)
    {
        DbId label = TextObjects.Create(_sheetScene, hook == "racealignclass" ? -1 : 1);
        if (label.IsNull) throw new InvalidOperationException("Missing CX character sheet label.");
        try
        {
            if (TextSlots.SetFont(label, "fnt_galahad14") < 0)
                throw new InvalidDataException("Missing character sheet font.");
            if (hook == null)
            {
                // The level-up button has one central text hook instead of two corners.
                int part = SheetPart(_sheetLevel, "text");
                Vector3 extent = SceneDb.HitObjBMax[_sheetLevel.Index] - SceneDb.HitObjBMin[_sheetLevel.Index];
                TextSlots.AttachToPart(label, _sheetLevel, part, 1);
                if (TextSlots.SetPositionOffset(label, new(-extent.X * .5f, extent.Y * .5f, 0)) == 0)
                    throw new InvalidOperationException("CX refused the level-up caption attachment.");
                TextSlots.SetMaxWidth(label, extent.X);
                TextSlots.SetMaxHeight(label, extent.Y);
            }
            else
            {
                string a = hook + "0", c = hook + "1";
                SheetPart(_sheetCharacter, a);
                SheetPart(_sheetCharacter, c);
                if (TextSlots.AttachCornersToObjects(label, _sheetCharacter, a, c) == 0)
                    throw new InvalidOperationException($"CX refused the character label {hook}.");
            }
            if (TextObjects.Of(label) is not { MaxWidth: > 0, MaxHeight: > 0 })
                throw new InvalidDataException($"Empty character label extent {hook ?? "levelup"}.");
            bool left = hook is "racealignclass" or "experience" or "nextlevel" || hook?.StartsWith('l') == true;
            TextSlots.SetAlignment(label, left ? 0 : .5f);
            TextSlots.SetAlignmentVertical(label, .5f);
            TextSlots.SetColorDefault(label, r, g, b, 1);
            TextSlots.SetText(label, PanelTextBytes(value));
            TextSlots.RefreshDisplay(label);
            DbAnim.ComposeFor(label);
            return label;
        }
        catch { TextObjects.Destroy(label); throw; }
    }

    private Vector4 StatisticsListBounds()
    {
        if (_sheetCharacter.IsNull) throw new InvalidOperationException("Missing character statistics list.");
        Vector3 p = PanelHook(_sheetPanel, "pages") / TextObjects.UnitPerPixel;
        Vector3 list = PanelHook(_sheetCharacter, "list") / TextObjects.UnitPerPixel;
        return new(list.X - p.X, p.Y - list.Y, _sheetWidth - list.X, _sheetDefaultHeight + list.Y);
    }

    private void CheckStatisticsImages(bool requireRecipe)
    {
        if (!_sheetPlaced || _sheetPage != 0) return;
        if (!SceneDb.Objects.Valid(_sheetCharacter) || SceneDb.ObjScene[_sheetCharacter.Index] != _sheetScene ||
            SceneDb.ObjAttachTo[_sheetCharacter.Index] != _sheetPanel)
            throw new InvalidOperationException("Detached CX character statistics page.");
        // Plane85 is the sole portrait. The shield and frame have their own materials.
        Check(_sheetCharacter, "plane85", _sheetPortrait);
        for (int i = 0; i < _sheetIcons.Length; ++i)
        {
            DbId id = _sheetIcons[i];
            if (!SceneDb.Objects.Valid(id) || SceneDb.ObjScene[id.Index] != _sheetScene ||
                SceneDb.ObjAttachTo[id.Index] != _sheetCharacter ||
                SceneDb.ObjAttachPart[id.Index] != SheetPart(_sheetCharacter, SheetAbilities[i] + "icon"))
                throw new InvalidOperationException($"Detached CX character icon {SheetAbilities[i]}.");
            Check(id, "icon", "gui_chrsht_" + SheetAbilities[i]);
        }

        void Check(DbId id, string name, string resource)
        {
            int p = SheetPart(id, name);
            if (!SheetImage(p).Equals(resource, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Wrong character image at {name}, expected {resource}.");
            if (resource.Length == 0) return;
            var tex = SceneDb.PartTex(p, 0);
            TexRegistry.ExpectKind(tex, TexKind.Plain);
            if (!TexRegistry.Resident(tex) || requireRecipe && SceneDb.PartRecipe[p] < 0)
                throw new InvalidDataException($"Missing CX texture or recipe for {resource}.");
        }
    }

    private void ReleaseStatistics()
    {
        foreach (DbId label in _sheetFields.Values) TextObjects.Destroy(label);
        _sheetFields.Clear();
        if (SceneDb.Objects.Valid(_sheetLevelCaption)) TextObjects.Destroy(_sheetLevelCaption);
        if (SceneDb.Objects.Valid(_sheetLevel)) DestroyModelObject(_sheetLevel);
        _sheetLevelCaption = _sheetLevel = default;
        for (int i = _sheetIcons.Length - 1; i >= 0; --i)
        {
            if (SceneDb.Objects.Valid(_sheetIcons[i])) DestroyModelObject(_sheetIcons[i]);
            _sheetIcons[i] = default;
        }
        if (SceneDb.Objects.Valid(_sheetCharacter)) DestroyModelObject(_sheetCharacter);
        _sheetCharacter = default;
        _sheetPortrait = "";
    }
}
