using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Spells = 28, SpellFirst = 12, SpellLevels = 10;
        private const int SpellEmpty = SpellFirst + SpellLevels, SpellCannotLearn = SpellEmpty + 1;
        private const int SpellMask = 15 | (((1 << SpellLevels) - 1) << SpellFirst);
        private static readonly string?[] SpellTags =
        [
            "OkButton", "CancelButton", "RecommendButton", "ResetButton", "Title", "RemainLabel",
            "TGuiLabel1", "AvailBox", null, "KnownBox", "AvailTitle", "KnownTitle"
        ];
        private bool IsSpells => Role == Spells;
        private int _spellLevel = -1;

        private static bool SpellLevelButton(int slot) => slot is >= SpellFirst and < SpellEmpty;

        private DbId SpellParent(int slot) => slot switch
        {
            >= SpellFirst and <= SpellEmpty => _controls[FeatAvailable],
            SpellCannotLearn => _controls[FeatKnown],
            _ => _panel
        };

        private void CreateSpellListControls(int side, GffStruct source, DbId list)
        {
            // CG_SPELLS shares the two ctl_cg_btn_feat row trees with CG_FEATS.
            // Its spell levels belong to AvailBox. Both titles are on the panel.
            var children = JournalChildren(source);
            string parent = JournalName(source, "Obj_Tag");
            if (side == 0)
                for (int level = 0; level < SpellLevels; ++level)
                {
                    var node = Child("SpellLevel" + level, 1);
                    DbId button = AttachBrowserControl(SpellFirst + level, node, list);
                    SetScrollClip(button, "uncheckedup");
                }

            int slot = side == 0 ? SpellEmpty : SpellCannotLearn;
            var status = Child(side == 0 ? "EmptySpellListLabel" : "CannotLearn", 9);
            AnchorCaption(slot, status, AttachBrowserControl(slot, status, list));

            GffStruct Child(string tag, int type)
            {
                if (!children.TryGetValue(tag, out var child) || child.Get("Obj_Type")?.Integer != type ||
                    !parent.Equals(JournalName(child, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Missing or detached CG_SPELLS control {tag}.");
                return child;
            }
        }

        private void BindSpellLevel(int slot, string icon)
        {
            DbId button = _controls[slot];
            if (_requested || icon.Length > 16 || string.IsNullOrWhiteSpace(icon) || !System.Text.Ascii.IsValid(icon) ||
                ObjectTex.Replace(button, "gui_replace01", icon, kind: TexKind.Plain) <= 0 ||
                !icon.Equals(SheetImage(EffectImagePart(button)), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Invalid CG_SPELLS level icon {slot - SpellFirst}.");
        }

        private void PlaceSpells(int level, bool empty, bool cannotLearn)
        {
            if (!_placed)
                for (int i = SpellFirst; i < SpellEmpty; ++i)
                    _ = EffectImagePart(_controls[i]);
            _spellLevel = level;
            _checks = level < 0 ? 0 : 1 << (SpellFirst + level);
            ShowNoteObject(_controls[SpellEmpty], empty);
            ShowNoteObject(_labels[SpellEmpty], empty);
            ShowNoteObject(_controls[SpellCannotLearn], cannotLearn);
            ShowNoteObject(_labels[SpellCannotLearn], cannotLearn);
        }

        private object SpellStats() => new
        {
            remaining = ReadNumber(_labels[FeatRemaining]), level = _spellLevel,
            available = _feats[0].Stats, known = _feats[1].Stats,
            empty = SceneDb.ObjVisible[_labels[SpellEmpty].Index],
            cannotLearn = SceneDb.ObjVisible[_labels[SpellCannotLearn].Index],
            levels = Enumerable.Range(SpellFirst, SpellLevels).Select(slot =>
            {
                var state = ChoiceIconState(_controls[slot]);
                int part = state.Part;
                return new
                {
                    slot, icon = part < 0 ? "" : SheetImage(part),
                    texture = state.Id.Value, resident = state.Resident, final = state.Final,
                    recipe = part < 0 ? -1 : SceneDb.PartRecipe[part]
                };
            }).ToArray()
        };
    }
}
