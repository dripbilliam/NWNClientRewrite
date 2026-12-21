using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Skills = 24, SkillPoints = 9, SkillCost = 10, SkillHeader = 11;
        private const int SkillDown = 2000, SkillUp = 3000, SkillRank = 4000;
        private const string SkillRowModel = "ctl_cg_btn_skill";
        private static readonly string?[] SkillTags =
        [
            "OkButton", "CancelButton", "RecommendButton", null, "Title", null, "HelpBox", "SkillsButtonBox",
            null, "PtsRemainingBox", "CostBox", null, "TGuiLabel2", "TGuiLabel3"
        ];

        private bool IsSkillChoice => Role == Skills;
        private string ChoiceModel => IsAssociate ? AssociateRowModel : IsDomains ? DomainRowModel : UsesFeatRows ? FeatRowModel : IsSkillChoice ? SkillRowModel : ChoiceRowModel;

        private void CreateSkillHeader(GffStruct list)
        {
            if (!JournalChildren(list).TryGetValue("TGuiLabel", out var header) ||
                header.Get("Obj_Type")?.Integer != 5 ||
                !JournalName(list, "Obj_Tag").Equals(JournalName(header, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Missing CG_SKILLS list caption.");
            CreateText(SkillHeader, header, ChooserListBox);
        }

        private void AttachSkillControls(ChooserRow row, string rank)
        {
            row.Down = PartyControl("ctl_cg_btn_skdn", _chooserScene, row.Button, "skilldown");
            row.Up = PartyControl("ctl_cg_btn_skup", _chooserScene, row.Button, "skillup");
            row.RankBox = PartyControl("ctl_cg_numbox3", _chooserScene, row.Button, "skillrank");
            SetScrollClip(row.Down, "up");
            SetScrollClip(row.Up, "up");
            DbId text = row.RankText = TextObjects.Create(_chooserScene, 1);
            if (text.IsNull || TextSlots.SetFont(text, _choiceFont) < 0)
                throw new InvalidDataException("Missing skill rank caption font.");
            TextSlots.AttachToPart(text, row.RankBox, JournalAnchor(row.RankBox, "text"), 1);
            TextSlots.SetTextWrapping(text, false);
            TextSlots.SetAlignment(text, .5f);
            TextSlots.SetAlignmentVertical(text, .5f);
            SetSkillRank(row, rank);
        }

        private void SetSkillRank(ChooserRow row, string rank)
        {
            if (_requested || string.IsNullOrWhiteSpace(rank) ||
                TextObjects.Of(row.RankText) == null || !SceneDb.Objects.Valid(row.RankBox) ||
                SceneDb.ObjAttachTo[row.RankText.Index] != row.RankBox ||
                SceneDb.ObjAttachTo[row.RankBox.Index] != row.Button ||
                SceneDb.ObjScene[row.RankText.Index] != _chooserScene)
                throw new InvalidOperationException("Missing or stale skill rank owner.");
            SetStoreText(row.RankText, rank, false);
        }

        private static void PoseSkillArrows(ChooserRow row, int index, int pressed, bool busy)
        {
            bool active = row.Enabled && !busy;
            SetArrowPose(row.Down, active && pressed == SkillDown + index);
            SetArrowPose(row.Up, active && pressed == SkillUp + index);
        }

        private static void SetArrowPose(DbId button, bool held)
        {
            string clip = held ? "down" : "up";
            if (DbAnim.CurrentAnimation(button) != clip) SetScrollClip(button, clip);
        }

        private DbId SkillChild(int slot)
        {
            if (!IsSkillChoice || slot < SkillDown) return default;
            int first = slot >= SkillRank ? SkillRank : slot >= SkillUp ? SkillUp : SkillDown;
            int index = slot - first;
            if ((uint)index >= _chooserRows.Count) return default;
            var row = _chooserRows[index];
            return first == SkillDown ? row.Down : first == SkillUp ? row.Up : row.RankBox;
        }

        private static int SkillHit(ChooserRow row, int index, DbId hit)
        {
            if (hit == row.Down) return SkillDown + index;
            if (hit == row.Up) return SkillUp + index;
            if (hit == row.RankBox || hit == row.RankText) return SkillRank + index;
            return -1;
        }
    }
}
