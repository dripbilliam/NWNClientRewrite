using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const string ChooserRowModel = "ctl_pre_btn_char";
        private const int ChooserRowBase = 1000;

        private sealed class ChooserRow(bool enabled)
        {
            internal bool Enabled = enabled;
            internal DbId Button, Name, Caption, Image;
            internal DbId Up, Down, RankBox, RankText, Arrow, Info;
            internal int PortraitPart = -1, DomainId = -1;
            internal DbId Remove;

            internal void Release()
            {
                if (SceneDb.Objects.Valid(Remove)) DestroyModelObject(Remove);
                if (SceneDb.Objects.Valid(Info)) DestroyModelObject(Info);
                if (SceneDb.Objects.Valid(Arrow)) DestroyModelObject(Arrow);
                if (SceneDb.Objects.Valid(RankText)) TextObjects.Destroy(RankText);
                if (SceneDb.Objects.Valid(RankBox)) DestroyModelObject(RankBox);
                if (SceneDb.Objects.Valid(Up)) DestroyModelObject(Up);
                if (SceneDb.Objects.Valid(Down)) DestroyModelObject(Down);
                if (SceneDb.Objects.Valid(Image)) DestroyModelObject(Image);
                if (SceneDb.Objects.Valid(Caption)) TextObjects.Destroy(Caption);
                if (SceneDb.Objects.Valid(Name)) TextObjects.Destroy(Name);
                if (SceneDb.Objects.Valid(Button)) DestroyModelObject(Button);
            }
        }

        private readonly List<ChooserRow> _chooserRows = new();
        private readonly SheetRail _chooserRail = new();
        private DbId _chooserScene, _chooserCamera;
        private System.Drawing.Rectangle _chooserClip;
        private int _chooserCount = -1, _chooserSelected = -1, _chooserTop, _chooserStep;
        private bool _chooserMeasured, _chooserReady;

        private bool UsesChoiceRows => HasChoiceList || IsInformation;
        private string ChooserButtonModel => IsInformation ? InformationVoiceModel : HasChoiceList ? ChoiceModel : ChooserRowModel;
        private DbId ChooserListBox => _controls[IsInformation ? InformationVoices : IsPortrait ? PortraitGrid : HasChoiceList ? ChoiceList : ChooserList];
        private Vector4 ChooserViewport() => ChooserViewport(ChooserListBox, IsAssociate || IsInformation);

        private static Vector4 ChooserViewport(DbId list, bool textCorners = false)
        {
            Vector3 top = PanelHook(list, textCorners ? "text0" : "top");
            Vector3 bottom = PanelHook(list, textCorners ? "text1" : "bottom");
            return SheetBox(Vector3.Min(top, bottom), Vector3.Max(top, bottom));
        }

        private void InitializeChooserRows()
        {
            string model = ChooserButtonModel;
            (_chooserScene, _chooserCamera) = MapScene(model);
            DbId list = ChooserListBox;
            _ = JournalAnchor(list, "listitem");
            _ = ChooserViewport();
            // Even an empty vault has the installed list increment. Read the
            // original row hook without instantiating an undisclosed character.
            _chooserStep = ChooserRowStep(model);
        }

        private static int ChooserRowStep(string resource)
        {
            var model = ModelCache.Acquire(resource) ??
                throw new InvalidDataException("Missing CX character chooser row.");
            try
            {
                int next = model.Find("next");
                if (next < 0) throw new InvalidDataException("Missing character chooser row spacing.");
                int step = checked((int)MathF.Round(-DbAnim.RestWorld(model, next).Translation.Y / TextObjects.UnitPerPixel));
                if (step <= 0) throw new InvalidDataException("Invalid character chooser row spacing.");
                return step;
            }
            finally { ModelCache.Release(model); }
        }

        private void BeginChooserRows(int list, int count, int selected)
        {
            if (_requested || list != 0 || count < 0 || count > SceneDb.MaxObjects / 3 ||
                (IsSkillChoice || IsDomains) && count > byte.MaxValue || IsDomains && selected != -1 || selected < -1 || selected >= count)
                throw new InvalidDataException("Invalid character list publication.");
            ClearChooserRows();
            _chooserCount = count;
            _chooserSelected = selected;
            _presents = _issued = 0;
        }

        private void AddChooserRow(int index, int flags, string name, string second, string third)
        {
            if (IsDomains) { AddDomain(index, flags, name, second); return; }
            if (_requested || index != _chooserRows.Count || index >= _chooserCount || flags is not (0 or 1) ||
                IsPackageChoice && flags != 1)
                throw new InvalidDataException("Invalid character chooser row.");
            if (UsesChoiceRows)
                AddChooserControl(ChooserButtonModel, ChooserListBox, _chooserScene, _chooserRows, SheetRowChain,
                    flags == 1, name, third, "", icon: second);
            else AddChooserControl(ChooserRowModel, ChooserListBox, _chooserScene, _chooserRows, SheetRowChain,
                    flags == 1, name, second, third);
        }

        private void AddChooserControl(string model, DbId list, DbId scene, List<ChooserRow> rows, int chain,
            bool enabled, string name, string caption, string portrait, string icon = "", FeatList? feats = null)
        {
            if (
                portrait.Length > 16 || !System.Text.Ascii.IsValid(portrait) ||
                portrait.Length != 0 && string.IsNullOrWhiteSpace(portrait))
                throw new InvalidDataException("Invalid character chooser row.");

            int index = rows.Count;
            var row = new ChooserRow(enabled);
            try
            {
                if (index == 0)
                {
                    row.Button = PartyControl(model, _scene, list, "listitem");
                    ObjectSlots.JoinScene(row.Button, Facade.ObjectShell(row.Button), scene,
                        SceneDb.SceneFacade[scene.Index]);
                }
                else if (index % chain == 0)
                {
                    // Preserve CX's maximum attachment depth at the actual next hook.
                    DbAnim.PartGetWorld(SheetPart(rows[^1].Button, "next"), out var position, out var rotation);
                    row.Button = PartyControl(model, scene);
                    MapPose(row.Button, position, rotation);
                }
                else row.Button = PartyControl(model, scene, rows[^1].Button, "next");
                SetScrollClip(row.Button, model == LobbyRowModel ? "disabled" : "uncheckedup");

                // Without a disclosed portrait, leave the installed material untouched.
                if (portrait.Length != 0)
                {
                    if (ObjectTex.Replace(row.Button, "gui_replace01", portrait, kind: TexKind.Plain) != 1)
                        throw new InvalidDataException("CX refused the character chooser portrait.");
                    int first = SceneDb.ObjPartFirst[row.Button.Index];
                    for (int p = first; p < first + SceneDb.ObjPartCount[row.Button.Index]; ++p)
                        if (portrait.Equals(SheetImage(p), StringComparison.OrdinalIgnoreCase))
                        {
                            row.PortraitPart = p;
                            break;
                        }
                    if (row.PortraitPart < 0) throw new InvalidDataException("Missing CX character portrait binding.");
                }
                if (IsDomains) AttachDomainControls(row, name);
                else row.Name = Caption("text0", "text1", name);
                if (model == ChoiceModel)
                {
                    AttachChoiceIcon(row, scene, icon);
                    if (feats != null) AttachFeatControls(row, feats);
                    else if (IsAssociate) AttachRowHelp(row, scene);
                    if (IsSkillChoice) AttachSkillControls(row, caption);
                }
                else if (model != InformationVoiceModel) row.Caption = Caption("label0", "label1", caption);
                rows.Add(row);
            }
            catch { row.Release(); throw; }

            DbId Caption(string first, string last, string value)
            {
                DbId id = TextObjects.Create(scene, 1);
                if (id.IsNull) throw new InvalidOperationException("CX refused a character row label.");
                try
                {
                    _ = SheetPart(row.Button, first);
                    _ = SheetPart(row.Button, last);
                    if (TextSlots.SetFont(id, feats?.Font ?? (model == ChoiceModel ? _choiceFont : "fnt_galahad14")) < 0 ||
                        TextSlots.AttachCornersToObjects(id, row.Button, first, last) == 0 ||
                        TextObjects.Of(id) is not { MaxWidth: > 0, MaxHeight: > 0 })
                        throw new InvalidDataException("Missing character row label font or anchors.");
                    TextSlots.SetAlignment(id, 0);
                    TextSlots.SetAlignmentVertical(id, .5f);
                    TextSlots.SetTextWrapping(id, false);
                    float colour = model == LobbyRowModel || model == ChoiceModel && !enabled ? .5f : 1;
                    TextSlots.SetColorDefault(id, colour, colour, colour, 1);
                    SetStoreText(id, WindowInputs.EncodeChat(value), false);
                    return id;
                }
                catch { TextObjects.Destroy(id); throw; }
            }
        }

        private void PlaceChooserRows(int x, int y, int pressed, int hover, bool busy = false)
        {
            if (_chooserCount != _chooserRows.Count)
                throw new InvalidOperationException("Incomplete character list.");
            PositionChooserCamera(_chooserCamera, ChooserViewport(), x, y, true);
            PoseChooserRows(_chooserRows, ChooserListBox, _chooserScene, SheetRowChain, _chooserSelected, pressed, hover, busy);
        }

        private void PoseChooserRows(List<ChooserRow> rows, DbId list, DbId scene, int chain, int selected, int pressed, int hover,
            bool busy = false, int first = ChooserRowBase)
        {
            bool chosen = IsDomains && scene == _scene;
            for (int i = 0; i < rows.Count; ++i)
            {
                var row = rows[i];
                DbId parent = chosen || i == 0 ? list : i % chain == 0 ? default : rows[i - 1].Button;
                if (!Attached(row.Button, parent) || !Attached(row.Name, row.Button) ||
                    (!row.Caption.IsNull && !Attached(row.Caption, row.Button)) ||
                    (!row.Image.IsNull && !Attached(row.Image, row.Button)) ||
                    IsDomains && (!Attached(row.Arrow, row.Button) || !Attached(row.Remove, row.Button)) ||
                    UsesFeatRows && !Attached(row.Arrow, row.Button) ||
                    (UsesFeatRows || IsAssociate) && !Attached(row.Info, row.Button) ||
                    IsSkillChoice && (!Attached(row.Down, row.Button) || !Attached(row.Up, row.Button) ||
                        !Attached(row.RankBox, row.Button) || !Attached(row.RankText, row.RankBox)))
                    throw new InvalidOperationException("Detached CX character chooser row.");
                // The existing CG_PACKAGE rows stay mounted during an operation.
                if (IsPackageChoice || IsAssociate) row.Enabled = !busy;
                if (IsAssociate)
                    PoseRowHelp(row, !busy && (hover == first + i || hover == AssociateInfo + i),
                        !busy && pressed == AssociateInfo + i);
                if (IsSkillChoice) PoseSkillArrows(row, i, pressed, busy);
                if (UsesFeatRows) PoseFeatControls(row, first + i, pressed, hover, busy);
                if (IsDomains) PoseDomainArrows(row, pressed, chosen);
                int slot = first + (IsDomains ? row.DomainId : i);
                bool down = pressed == slot;
                // CG_CLASS permits selecting an unavailable class to read its requirements.
                string clip = !row.Enabled && !IsClassChoice || (IsSkillChoice || UsesFeatRows) && busy ? "disabled"
                    : i == selected ? (down ? "checkeddown" : "checkedup")
                    : down ? "uncheckeddown" : hover == slot ? "hilite" : "uncheckedup";
                if (DbAnim.CurrentAnimation(row.Button) != clip) SetScrollClip(row.Button, clip);
            }

            bool Attached(DbId id, DbId parent) => SceneDb.Objects.Valid(id) &&
                SceneDb.ObjScene[id.Index] == scene && SceneDb.ObjAttachTo[id.Index] == parent;
        }

        private Vector4 ChooserWindow(int list, int top, float sizeTime)
        {
            if (_requested || list != 0 || top < 0 || _chooserCount != _chooserRows.Count)
                throw new InvalidOperationException("Invalid character chooser scroll.");
            _chooserReady = _chooserMeasured = false;
            var range = ScrollChooserList(ChooserListBox, _chooserCamera, _chooserRail, _chooserCount, _chooserStep,
                top, sizeTime, out _chooserTop);
            _chooserMeasured = true;
            return range;
        }

        private Vector4 ScrollChooserList(DbId list, DbId camera, SheetRail rail, int count, int step,
            int top, float sizeTime, out int actualTop)
        {
            Vector4 box = ChooserViewport(list, IsAssociate || IsInformation);
            int total = checked(count * step);
            actualTop = Math.Clamp(top, 0, Math.Max(0, total - (int)MathF.Round(box.W)));
            DbCamera.SetPosition(camera, new(box.X * TextObjects.UnitPerPixel,
                -(box.Y + box.W + actualTop) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
            return new(total, actualTop, step, rail.Begin(_scene, list, sizeTime));
        }

        private void SetChooserRail(int list, float time, float offset, string up, string down)
        {
            if (_requested || list != 0 || !_chooserMeasured)
                throw new InvalidOperationException("Missing character chooser scroll measurement.");
            _chooserRail.Set(time, offset, up, down);
            _chooserReady = true;
        }

        private Vector4 ChooserBounds(int slot)
        {
            if (slot is 31 or 32 or >= 80 and <= 85 or >= LobbyRowBase) return LobbyBounds(slot);
            if (slot is 30 or >= 70 and <= 75 or >= RecordRowBase) return RecordRowBounds(slot);
            if (slot is >= 16 and <= 19 or 29 or >= 50 and <= 55) return RecordBounds(slot);
            if (slot == 28) return ChooserViewport();
            if (slot is >= 40 and <= 45)
                return _chooserRail.Bounds(ChooserListBox, slot switch { 44 => 1, 45 => 0, _ => slot - 38 });
            if (IsDomains) return DomainBounds(slot);
            DbId child = IsAssociate && slot >= AssociateInfo && slot - AssociateInfo < _chooserRows.Count
                ? _chooserRows[slot - AssociateInfo].Info : SkillChild(slot);
            if (!_chooserMeasured || child.IsNull && (uint)(slot - ChooserRowBase) >= _chooserRows.Count)
                throw new ArgumentOutOfRangeException(nameof(slot));
            if (IsPortrait) return PortraitCellBounds(_chooserRows[slot - ChooserRowBase]);
            DbId control = child.IsNull ? _chooserRows[slot - ChooserRowBase].Button : child;
            return ChooserControlBounds(control, _chooserTop, ChooserViewport());
        }

        private static Vector4 ChooserControlBounds(DbId control, int top, Vector4 viewport)
        {
            int obj = control.Index;
            Vector4 rect = SheetBox(SceneDb.HitObjBMin[obj], SceneDb.HitObjBMax[obj]);
            rect.Y -= top;
            return ClippedChooserRow(rect, viewport);
        }

        private static Vector4 ClippedChooserRow(Vector4 rect, Vector4 view)
        {
            float left = Math.Max(rect.X, view.X), top = Math.Max(rect.Y, view.Y);
            float right = Math.Min(rect.X + rect.Z, view.X + view.Z), bottom = Math.Min(rect.Y + rect.W, view.Y + view.W);
            return right > left && bottom > top ? new(left, top, right - left, bottom - top) : default;
        }

        private void RequestChooserRows()
        {
            if (!_chooserReady || _chooserCount != _chooserRows.Count)
                throw new InvalidOperationException("Missing character chooser row publication.");
            _chooserClip = _chooserRows.Count == 0 ? default : SubmitChooserView(_chooserScene, _chooserCamera);
        }

        private object ChooserStats => new
        {
            record = RecordStats, server = LobbyServerStats(), players = LobbyPlayersStats(),
            help = HasChoiceList && HasDescription ? DescriptionReceipt() : null,
            points = IsSkillChoice ? ReadNumber(_labels[SkillPoints]) : null,
            cost = IsSkillChoice ? ReadNumber(_labels[SkillCost]) : null,
            page = _chooserPage, list = ChooserListBox.Value,
            model = SceneDb.ObjModel[ChooserListBox.Index]?.Name,
            scene = _chooserScene.Value, camera = _chooserCamera.Value,
            count = _chooserCount, selected = _chooserSelected, top = _chooserTop, step = _chooserStep,
            total = _chooserRows.Count * _chooserStep, viewport = MathF.Round(ChooserViewport().W),
            clipped = !_chooserClip.IsEmpty, rail = _chooserRail.Stats,
            chosen = IsDomains ? _domainChosen.Select(ChoiceRowStats).ToArray() : null,
            selectedChosen = _domainChosenIndex,
            rows = UsesChoiceRows ? _chooserRows.Select(ChoiceRowStats).ToArray() : _chooserRows.Select(ChooserRowStats).ToArray()
        };

        private static object ChooserRowStats(ChooserRow row, int index) => new
        {
            index, button = row.Button.Value, parent = SceneDb.ObjAttachTo[row.Button.Index].Value,
            model = SceneDb.ObjModel[row.Button.Index]?.Name, clip = DbAnim.CurrentAnimation(row.Button), enabled = row.Enabled,
            nameText = row.Name.Value, nameVertices = TextObjects.Of(row.Name)!.QuadVerts,
            captionText = row.Caption.Value, captionVertices = TextObjects.Of(row.Caption)!.QuadVerts,
            portrait = row.PortraitPart >= 0, recipe = row.PortraitPart < 0 ? -1 : SceneDb.PartRecipe[row.PortraitPart]
        };

        private void ClearChooserRows()
        {
            _chooserReady = _chooserMeasured = false;
            _chooserClip = default;
            var owners = IsDomains ? _domainRows : _chooserRows;
            for (int i = owners.Count - 1; i >= 0; --i) owners[i].Release();
            if (IsDomains)
            {
                _domainRows.Clear();
                _domainChosen.Clear();
                _domainChosenIndex = -1;
            }
            _chooserRows.Clear();
            _chooserCount = _chooserSelected = -1;
            _chooserTop = 0;
        }

        private void ReleaseChooserRows()
        {
            ClearChooserRows();
            _chooserRail.Release();
            if (SceneDb.Cameras.Valid(_chooserCamera)) DestroySceneCamera(_chooserCamera);
            if (SceneDb.Scenes.Valid(_chooserScene)) DestroyScene(_chooserScene);
        }
    }
}
