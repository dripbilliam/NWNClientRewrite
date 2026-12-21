using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Race = 17, RaceList = 7;
        private const string RaceRowModel = "ctl_cg_btn_class";
        private static readonly string?[] RaceTags =
            ["OkButton", "CancelButton", "RecommendButton", "SubRaceButton", "Title", null, "HelpBox", "RaceListBox"];
        private bool IsRace => Role == Race;
        private string _raceFont = "";

        private void CreateRaceList(GffStruct list)
        {
            if (list.Get("Obj_Caption")?.Struct is not { } caption)
                throw new InvalidDataException("Missing CG_RACE list caption.");
            _raceFont = JournalName(caption, "AurString_Font");
            InitializeChooserRows();
        }

        private void RequireRaceList()
        {
            if (!SceneDb.Scenes.Valid(_chooserScene) || !SceneDb.Cameras.Valid(_chooserCamera) ||
                SceneDb.CamScene[_chooserCamera.Index] != _chooserScene || !SceneDb.Objects.Valid(ChooserListBox))
                throw new InvalidOperationException("Stale CG_RACE list.");
        }

        private void AttachRaceIcon(ChooserRow row, string icon)
        {
            if (icon.Length == 0) return;
            if (icon.Length > 16 || !System.Text.Ascii.IsValid(icon) || string.IsNullOrWhiteSpace(icon))
                throw new InvalidDataException("Invalid CG_RACE icon.");
            row.Image = PartyControl("gui_icon_1x1s", _chooserScene, row.Button, "icon");
            if (ObjectTex.Replace(row.Image, "gui_replace01", icon, kind: TexKind.Plain) != 1 ||
                !icon.Equals(SheetImage(SheetPart(row.Image, "icon")), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Missing CG_RACE icon binding.");
        }

        private static object RaceRowStats(ChooserRow row, int index)
        {
            int part = row.Image.IsNull ? -1 : SheetPart(row.Image, "icon");
            return new
            {
                index, button = row.Button.Value, parent = SceneDb.ObjAttachTo[row.Button.Index].Value,
                model = SceneDb.ObjModel[row.Button.Index]?.Name, clip = DbAnim.CurrentAnimation(row.Button), enabled = row.Enabled,
                nameText = row.Name.Value, nameVertices = TextObjects.Of(row.Name)!.QuadVerts,
                image = row.Image.Value, imageModel = part < 0 ? null : SceneDb.ObjModel[row.Image.Index]?.Name,
                imageParent = part < 0 ? 0u : SceneDb.ObjAttachTo[row.Image.Index].Value,
                icon = part < 0 ? "" : SheetImage(part), recipe = part < 0 ? -1 : SceneDb.PartRecipe[part]
            };
        }
    }
}
