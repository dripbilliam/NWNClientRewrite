using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Portrait = 19, PortraitPreview = 3, PortraitGrid = 4;
        private static readonly string?[] PortraitTags = ["OkButton", "CancelButton", "Title", "Portrait"];
        private bool IsPortrait => Role == Portrait;
        private int _portraitColumns, _portraitRange, _portraitChoices, _portraitNext;
        private int _previewPart = -1;
        private bool _previewReady;

        private void CreatePortraitGrid()
        {
            _previewPart = PortraitPlane(_controls[PortraitPreview]);
            _controls[PortraitGrid] = PartyControl("ctl_cg_portraits", _scene, _panel, "portraits");
            _ = JournalAnchor(ChooserListBox, "nextrow");
            _ = ChooserViewport();
            (_chooserScene, _chooserCamera) = MapScene("ctl_cg_mportrait");
        }

        private static int PortraitPlane(DbId obj)
        {
            int first = SceneDb.ObjPartFirst[obj.Index], match = -1;
            for (int p = first; p < first + SceneDb.ObjPartCount[obj.Index]; ++p)
            {
                if (SceneDb.PartMeshDef[p] is not { } mesh ||
                    !string.Equals(mesh.Textures[0], "gui_replace01", StringComparison.OrdinalIgnoreCase)) continue;
                if (match >= 0) throw new InvalidDataException("Ambiguous CG_PORTRAIT image plane.");
                match = p;
            }
            return match >= 0 ? match : throw new InvalidDataException("Missing CG_PORTRAIT image plane.");
        }

        private void RequirePortraitGrid()
        {
            if (!SceneDb.Scenes.Valid(_chooserScene) || !SceneDb.Cameras.Valid(_chooserCamera) ||
                SceneDb.CamScene[_chooserCamera.Index] != _chooserScene ||
                !SceneDb.Objects.Valid(ChooserListBox) || !SceneDb.Objects.Valid(_controls[PortraitPreview]) ||
                _previewPart < 0 || SceneDb.PartObj[_previewPart] != _controls[PortraitPreview])
                throw new InvalidOperationException("Stale CG_PORTRAIT scene.");
        }

        // The chooser supplies the actual physical assignments, selected slot
        // and scroll range. Rows stay on their authored hooks across rebindings.
        internal void BeginPortraits(int count, int selected, int choices, int range, int step, int columns)
        {
            RequireActive();
            if (!IsPortrait || _requested || count is < 0 or > 24 || count > choices ||
                selected < -1 || selected >= count || step <= 0 || range <= 0 || columns is < 1 or > 24 ||
                _portraitColumns != 0 && columns != _portraitColumns)
                throw new InvalidDataException("Invalid CG_PORTRAIT pool inputs.");
            _presents = _issued = 0;
            _previewReady = _placed = _chooserReady = _chooserMeasured = false;
            _chooserClip = default;
            _portraitColumns = columns;
            _portraitRange = range;
            _portraitChoices = choices;
            _portraitNext = 0;
            _chooserCount = count;
            _chooserSelected = selected;
            _chooserStep = step;
            _chooserTop = 0;
            while (_chooserRows.Count > count)
            {
                _chooserRows[^1].Release();
                _chooserRows.RemoveAt(_chooserRows.Count - 1);
            }
            while (_chooserRows.Count < count)
            {
                int index = _chooserRows.Count;
                var row = new ChooserRow(false);
                try
                {
                    const string model = "ctl_cg_mportrait";
                    if (index == 0)
                    {
                        row.Button = PartyControl(model, _scene, ChooserListBox, "nextrow");
                        ObjectSlots.JoinScene(row.Button, Facade.ObjectShell(row.Button), _chooserScene,
                            SceneDb.SceneFacade[_chooserScene.Index]);
                    }
                    else row.Button = PartyControl(model, _chooserScene, _chooserRows[^1].Button,
                        index % columns == 0 ? "nextrow" : "next");
                    SetScrollClip(row.Button, "uncheckedup");
                    row.PortraitPart = PortraitPlane(row.Button);
                    _chooserRows.Add(row);
                }
                catch { row.Release(); throw; }
            }
        }

        private static void BindPortrait(DbId button, int part, string resource)
        {
            if (!SceneDb.Objects.Valid(button) || SceneDb.PartObj[part] != button ||
                resource.Length > 16 || string.IsNullOrWhiteSpace(resource) || !System.Text.Ascii.IsValid(resource) ||
                ObjectTex.Replace(button, "gui_replace01", resource, kind: TexKind.Plain) != 1 ||
                !resource.Equals(SheetImage(part), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid CG_PORTRAIT texture assignment.");
        }

        private void SetPortraitCell(int index, int flags, string resource)
        {
            if (_requested || index != _portraitNext || index >= _chooserCount ||
                flags is not (0 or 1) || (flags == 0) != (resource.Length == 0) ||
                flags == 0 && index == _chooserSelected)
                throw new InvalidDataException("Invalid or out-of-order CG_PORTRAIT slot.");
            var row = _chooserRows[index];
            if (flags == 1) BindPortrait(row.Button, row.PortraitPart, resource);
            else
            {
                ObjectTex.Restore(row.Button);
                if (SceneDb.PartTexId[row.PortraitPart * 4] != 0)
                    throw new InvalidOperationException("Retained empty portrait assignment.");
            }
            row.Enabled = flags == 1;
            ++_portraitNext;
        }

        private void SetPortraitPreview(string resource)
        {
            if (_requested || _chooserCount < 0 || _previewReady)
                throw new InvalidOperationException("Missing or duplicate CG_PORTRAIT preview publication.");
            BindPortrait(_controls[PortraitPreview], _previewPart, resource);
            _previewReady = true;
        }

        private void PlacePortraits(int x, int y, int pressed)
        {
            if (!_previewReady || _portraitNext != _chooserCount || _chooserRows.Count != _chooserCount)
                throw new InvalidOperationException("Incomplete CG_PORTRAIT publication.");
            PositionChooserCamera(_chooserCamera, ChooserViewport(), x, y, false);
            for (int i = 0; i < _chooserRows.Count; ++i)
            {
                var row = _chooserRows[i];
                DbId parent = i == 0 ? ChooserListBox : _chooserRows[i - 1].Button;
                if (!SceneDb.Objects.Valid(row.Button) || SceneDb.ObjScene[row.Button.Index] != _chooserScene ||
                    SceneDb.ObjAttachTo[row.Button.Index] != parent || SceneDb.PartObj[row.PortraitPart] != row.Button)
                    throw new InvalidOperationException("Detached CG_PORTRAIT button.");
                string clip = CheckClip(i == _chooserSelected, row.Enabled && pressed == ChooserRowBase + i, false);
                if (DbAnim.CurrentAnimation(row.Button) != clip) SetScrollClip(row.Button, clip);
            }
        }

        private Vector4 PortraitWindow(int list, int top, float sizeTime)
        {
            if (_requested || list != 0 || top < 0 || top >= _portraitRange || !_previewReady ||
                _portraitNext != _chooserCount)
                throw new InvalidOperationException("Invalid CG_PORTRAIT scroll input.");
            _chooserReady = _chooserMeasured = false;
            _chooserTop = top;
            float span = _chooserRail.Begin(_scene, ChooserListBox, sizeTime);
            _chooserMeasured = true;
            return new(PortraitTotal, _chooserTop, _chooserStep, span);
        }

        private int PortraitTotal => checked((int)MathF.Round(ChooserViewport().W) + _portraitRange - 1);

        private Vector4 PortraitCellBounds(ChooserRow row)
        {
            // The inactive border is back-facing and extends beyond the image.
            // Query the actual photograph; clicks still use CX's full CastPanel.
            int part = row.PortraitPart;
            TileBuild.Bounds(SceneDb.HitPartBMin[part], SceneDb.HitPartBMax[part], SceneDb.PartWorld[part],
                out var lo, out var hi);
            return ClippedChooserRow(SheetBox(lo, hi), ChooserViewport());
        }

        private object PortraitStats => new
        {
            list = ChooserListBox.Value, model = SceneDb.ObjModel[ChooserListBox.Index]?.Name,
            scene = _chooserScene.Value, camera = _chooserCamera.Value, count = _chooserCount,
            selected = _chooserSelected, top = _chooserTop, step = _chooserStep, choices = _portraitChoices,
            columns = _portraitColumns, range = _portraitRange, total = PortraitTotal, viewport = MathF.Round(ChooserViewport().W),
            clipped = !_chooserClip.IsEmpty, rail = _chooserRail.Stats, bound = _portraitNext,
            preview = PortraitBinding(_controls[PortraitPreview], _previewPart, -1, _previewReady),
            rows = _chooserRows.Select((row, i) => PortraitBinding(row.Button, row.PortraitPart, i, row.Enabled)).ToArray()
        };

        private static object PortraitBinding(DbId button, int part, int index, bool enabled) => new
        {
            index, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value, enabled,
            model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button),
            part, texture = SceneDb.PartTexId[part * 4], resource = SheetImage(part), recipe = SceneDb.PartRecipe[part]
        };
    }
}
