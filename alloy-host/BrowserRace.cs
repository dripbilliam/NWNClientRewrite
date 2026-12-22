using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        internal const int ClassChoice = 20;
        private const int Race = 17, PackageChoice = 23, ChoiceList = 7;
        private const string ChoiceRowModel = "ctl_cg_btn_class";
        private static readonly string?[] RaceTags =
            ["OkButton", "CancelButton", "RecommendButton", "SubRaceButton", "Title", null, "HelpBox", "RaceListBox"];
        private static readonly string?[] ClassTags =
            ["OkButton", "CancelButton", "RecommendButton", null, "Title", null, "HelpBox", "ClassListBox"];
        private static readonly string?[] PackageTags =
            ["OkButton", "CancelButton", "RecommendButton", "ConfigurePckg", "Title", null, "HelpBox", "ClassListBox"];
        private bool IsRace => Role == Race;
        private bool IsClassChoice => Role == ClassChoice;
        private bool IsPackageChoice => Role == PackageChoice;
        private bool HasChoiceList => IsRace || IsClassChoice || IsPackageChoice || IsSkillChoice || IsDomains || IsAssociate;
        private string _choiceFont = "";

        private void CreateChoiceList(GffStruct list)
        {
            if (list.Get("Obj_Caption")?.Struct is not { } caption)
                throw new InvalidDataException("Missing character choice list caption.");
            _choiceFont = JournalName(caption, "AurString_Font");
            if (IsSkillChoice) CreateSkillHeader(list);
            InitializeChooserRows();
        }

        private void RequireChoiceList()
        {
            if (!SceneDb.Scenes.Valid(_chooserScene) || !SceneDb.Cameras.Valid(_chooserCamera) ||
                SceneDb.CamScene[_chooserCamera.Index] != _chooserScene || !SceneDb.Objects.Valid(ChooserListBox))
                throw new InvalidOperationException("Stale character choice list.");
        }

        private static void AttachChoiceIcon(ChooserRow row, DbId scene, string icon)
        {
            if (icon.Length == 0) return;
            if (icon.Length > 16 || !System.Text.Ascii.IsValid(icon) || string.IsNullOrWhiteSpace(icon))
                throw new InvalidDataException("Invalid character choice icon.");
            row.Image = PartyControl("gui_icon_1x1s", scene, row.Button, "icon");
            if (ObjectTex.Replace(row.Image, "gui_replace01", icon, kind: TexKind.Plain) != 1 ||
                !icon.Equals(SheetImage(SheetPart(row.Image, "icon")), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Missing character choice icon binding.");
        }

        // Only an actual object override is evidence of a supplied icon.
        // PartTex by itself can also resolve the model's default texture.
        private static (int Part, TexId Id, bool Resident, bool Final) ChoiceIconState(DbId image)
        {
            if (SceneDb.Objects.Valid(image))
            {
                int first = SceneDb.ObjPartFirst[image.Index];
                for (int part = first; part < first + SceneDb.ObjPartCount[image.Index]; ++part)
                {
                    if (SceneDb.PartTexId[part * 4] == 0) continue;
                    var id = SceneDb.PartTex(part, 0);
                    return (part, id, TexRegistry.Resident(id), TexRegistry.Final(id));
                }
            }
            return (-1, default, false, false);
        }

        private static object ChoiceRowStats(ChooserRow row, int index)
        {
            var state = ChoiceIconState(row.Image);
            int part = row.Image.IsNull ? -1 : SheetPart(row.Image, "icon");
            return new
            {
                index, button = row.Button.Value, parent = SceneDb.ObjAttachTo[row.Button.Index].Value,
                model = SceneDb.ObjModel[row.Button.Index]?.Name, clip = DbAnim.CurrentAnimation(row.Button), enabled = row.Enabled,
                nameText = row.Name.Value, nameVertices = TextObjects.Of(row.Name)!.QuadVerts,
                id = row.DomainId, add = row.Arrow.Value, remove = row.Remove.Value,
                addVisible = !row.Arrow.IsNull && SceneDb.ObjVisible[row.Arrow.Index],
                removeVisible = !row.Remove.IsNull && SceneDb.ObjVisible[row.Remove.Index],
                addClip = row.Arrow.IsNull ? null : DbAnim.CurrentAnimation(row.Arrow),
                removeClip = row.Remove.IsNull ? null : DbAnim.CurrentAnimation(row.Remove),
                removeParent = row.Remove.IsNull ? 0u : SceneDb.ObjAttachTo[row.Remove.Index].Value,
                arrow = row.Arrow.Value, info = row.Info.Value,
                arrowParent = row.Arrow.IsNull ? 0u : SceneDb.ObjAttachTo[row.Arrow.Index].Value,
                infoParent = row.Info.IsNull ? 0u : SceneDb.ObjAttachTo[row.Info.Index].Value,
                arrowClip = row.Arrow.IsNull ? null : DbAnim.CurrentAnimation(row.Arrow),
                infoClip = row.Info.IsNull ? null : DbAnim.CurrentAnimation(row.Info),
                arrowModel = row.Arrow.IsNull ? null : SceneDb.ObjModel[row.Arrow.Index]?.Name,
                infoModel = row.Info.IsNull ? null : SceneDb.ObjModel[row.Info.Index]?.Name,
                infoVisible = !row.Info.IsNull && SceneDb.ObjVisible[row.Info.Index],
                rank = row.RankText.IsNull ? null : ReadNumber(row.RankText),
                rankBox = row.RankBox.Value, rankText = row.RankText.Value,
                rankVertices = row.RankText.IsNull ? 0 : TextObjects.Of(row.RankText)!.QuadVerts,
                rankParent = row.RankBox.IsNull ? 0u : SceneDb.ObjAttachTo[row.RankBox.Index].Value,
                up = row.Up.Value, down = row.Down.Value,
                upParent = row.Up.IsNull ? 0u : SceneDb.ObjAttachTo[row.Up.Index].Value,
                downParent = row.Down.IsNull ? 0u : SceneDb.ObjAttachTo[row.Down.Index].Value,
                upClip = row.Up.IsNull ? null : DbAnim.CurrentAnimation(row.Up),
                downClip = row.Down.IsNull ? null : DbAnim.CurrentAnimation(row.Down),
                image = row.Image.Value, imageModel = part < 0 ? null : SceneDb.ObjModel[row.Image.Index]?.Name,
                imageParent = part < 0 ? 0u : SceneDb.ObjAttachTo[row.Image.Index].Value,
                texture = state.Id.Value, resident = state.Resident, final = state.Final,
                icon = part < 0 ? "" : SheetImage(part), recipe = part < 0 ? -1 : SceneDb.PartRecipe[part]
            };
        }
    }
}
