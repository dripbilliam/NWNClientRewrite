using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Appearance = 33, AppearanceFrame = 3, AppearanceRow = 4, AppearancePanel = 11,
            AppearanceView = 12, AppearanceArrow = 16, AppearanceSwatch = 24, AppearanceBoard = 28;
        private const int AppearanceMask = 3 | (1 << AppearanceView) | (0xfff << AppearanceArrow);
        private const string SwatchTexture = "gui_cg_color_tmp";
        private static readonly string[] AppearanceTags =
        [
            "OkButton", "CancelButton", "Title", "ModelViewer", "BodyButton", "HeadButton",
            "TattooButton", "ClothingButton", "SkinButton", "HairButton", "TattooColButton"
        ];
        private bool IsAppearance => Role == Appearance;
        private DbId _boardScene, _boardCamera;
        private DbId[] _boards = [];
        private int _appearanceBoard = -1;

        // The installed form has seven static captioned rows. Their button1
        // and button2 hooks are the attachment points used by CG_APPEARANCE.
        private DbId AppearanceParent(int slot) => slot switch
        {
            >= AppearanceArrow and < AppearanceSwatch => _controls[AppearanceRow + (slot - AppearanceArrow) / 2],
            >= AppearanceSwatch and < AppearanceBoard => _controls[AppearanceRow + 4 + Math.Min(slot - AppearanceSwatch, 2)],
            _ => _panel
        };

        private void CreateAppearance()
        {
            GffStruct root = JournalGui(_catalog, "cg_appearance");
            string frame = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
            if (root.Get("Obj_Type")?.Integer != 3 || !frame.Equals("pnl_chr_genm", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid CG_APPEARANCE frame.");
            var children = JournalChildren(root);
            (_scene, _camera) = MapScene(frame.ToUpperInvariant());
            _panel = PartyControl(frame, _scene);
            for (int slot = 0; slot < AppearanceTags.Length; ++slot)
            {
                string tag = AppearanceTags[slot];
                int type = slot switch { 2 => 5, AppearanceFrame => 3, _ => 9 };
                if (!children.TryGetValue(tag, out var source) || source.Get("Obj_Type")?.Integer != type ||
                    !JournalName(source, "Obj_Parent").Equals(parent, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Missing CG_APPEARANCE control {tag}.");
                DbId owner = type == 5 ? _panel : AttachBrowserControl(slot, source, _panel);
                if (slot == AppearanceFrame) continue;
                if (type == 9) SetScrollClip(owner, "up");
                if (slot >= AppearanceRow) AnchorCaption(slot, source, owner);
                else CreateText(slot, source, owner);
            }
            for (int slot = AppearanceArrow; slot < AppearanceBoard; ++slot)
            {
                bool second = slot < AppearanceSwatch ? (slot & 1) != 0 : slot == AppearanceBoard - 1;
                string model = slot < AppearanceSwatch ? second ? "ctl_cg_btn_right" : "ctl_cg_btn_left" :
                    slot < AppearanceSwatch + 2 ? "ctl_cg_btn_colw" : "ctl_cg_btn_col";
                DbId button = _controls[slot] = PartyControl(model, _scene, AppearanceParent(slot), second ? "button2" : "button1");
                SetScrollClip(button, "up");
            }

            // The unclaimed empty TGuiLabel4 lies outside the frame. The
            // viewer hooks also delimit the preparing / error message.
            HitFeed.Fold();
            Vector4 box = SheetBox(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMax[_panel.Index]);
            _extent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
            DbId status = _labels[CreationStatus] = TextObjects.Create(_scene, -1);
            if (status.IsNull || children["Title"].Get("Obj_Caption")?.Struct is not { } style ||
                TextSlots.SetFont(status, JournalName(style, "AurString_Font")) < 0 ||
                TextSlots.AttachCornersToObjects(status, _controls[AppearanceFrame], "charmodel", "charmodeltop") == 0 ||
                TextObjects.Of(status) is not { MaxWidth: > 0, MaxHeight: > 0 })
                throw new InvalidDataException("Missing CG_APPEARANCE model viewer.");
            TextSlots.SetAlignment(status, .5f);
            TextSlots.SetAlignmentVertical(status, .5f);
            TextSlots.SetTextWrapping(status, true);
            DbAnim.ComposeFor(status);
            _boards = new DbId[AppearanceBoard - AppearanceSwatch];
        }

        private Vector4 AppearanceViewer
        {
            get
            {
                DbId viewer = _controls[AppearanceFrame];
                Vector4 box = SheetBox(PanelHook(viewer, "charmodel"), PanelHook(viewer, "charmodeltop"));
                box.X -= _extent.X;
                box.Y -= _extent.Y;
                return box;
            }
        }

        private static int SwatchRow(int part) => part >= 0 && SceneDb.PartPltOwn[part]
            ? SceneDb.PartPltRow[part * PltColors.Layers] : -1;

        private void SetSwatch(int slot, int value)
        {
            DbId button = _controls[slot];
            int part = ChoiceIconState(button).Part;
            if (value == -1)
            {
                if (part >= 0) ObjectTex.Restore(button);
                ShowNoteObject(button, false);
                return;
            }
            ShowNoteObject(button, true);
            // ReplaceTexturePLT takes a global row. Skin, hair and both
            // tattoos use banks 0, 1 and 6 of CX's actual master palette.
            int bank = slot == AppearanceSwatch ? 0 : slot == AppearanceSwatch + 1 ? 1 : 6;
            int row = bank * PltPalettes.RowsPerSlot + value;
            if (SwatchRow(part) == row) return;
            if (ObjectTex.Replace(button, "gui_replace01", SwatchTexture, rows: [row], kind: TexKind.Plt) <= 0)
                throw new InvalidDataException($"Missing CG_APPEARANCE swatch {slot}.");
            part = EffectImagePart(button);
            if (SwatchRow(part) != row || !SheetImage(part).Equals(SwatchTexture, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Unbound CG_APPEARANCE palette.");
        }

        internal void PlaceAppearance(int x, int y, int pressed, int hover, int enabled, int board,
            int skin, int hair, int tattoo1, int tattoo2)
        {
            RequireActive();
            if (!IsAppearance || _requested || (enabled & ~AppearanceMask) != 0 || !Valid(pressed) || !Valid(hover) ||
                board != -1 && (board is < AppearanceSwatch or >= AppearanceBoard || (enabled & (1 << board)) == 0))
                throw new InvalidDataException("Invalid CG_APPEARANCE input.");
            if (!_placed)
                for (int slot = 0; slot < AppearanceTags.Length; ++slot)
                    if (slot != AppearanceFrame && TextObjects.Of(_labels[slot]) is not { LineCount: > 0 })
                        throw new InvalidOperationException($"Missing CG_APPEARANCE label {slot}.");

            ReadOnlySpan<int> colors = [skin, hair, tattoo1, tattoo2];
            for (int i = 0; i < colors.Length; ++i)
            {
                int slot = AppearanceSwatch + i;
                if (colors[i] is < -1 or > 255 || colors[i] < 0 && (enabled & (1 << slot)) != 0)
                    throw new InvalidDataException("Invalid CG_APPEARANCE color.");
                SetSwatch(slot, colors[i]);
            }
            for (int slot = 0; slot < AppearanceBoard; ++slot)
            {
                if (!IsButton(slot)) continue;
                bool active = (enabled & (1 << slot)) != 0;
                string clip = slot >= AppearanceArrow ? active && pressed == slot ? "down" : "up" :
                    !active ? "disabled" : pressed == slot ? "down" : hover == slot ? "hilite" : "up";
                SetScrollClip(_controls[slot], clip);
                if (slot <= 1 && (!_placed || ((_enabled ^ enabled) & (1 << slot)) != 0))
                {
                    float light = active ? 1 : .5f;
                    TextSlots.SetColorDefault(_labels[slot], light, light, light, 1);
                }
            }
            bool moved = PositionPanel(x, y, 0);
            PlaceBoard(board, moved);
            _enabled = enabled;
            _placed = true;
            HitFeed.Fold();

            bool Valid(int slot) => slot == -1 || IsButton(slot) || slot is AppearanceView or AppearanceBoard;
        }

        private DbId CurrentBoard => _boards[_appearanceBoard - AppearanceSwatch];

        // The color board extends over the model viewer. Submit its own
        // GUI layer last while keeping its authored attachment to the swatch.
        private void PlaceBoard(int board, bool moved)
        {
            if (board != _appearanceBoard)
            {
                if (_appearanceBoard >= 0) ShowNoteObject(CurrentBoard, false);
                _appearanceBoard = board;
                _presents = _issued = 0;
                moved = true;
            }
            if (board < 0) return;
            if (_boardScene.IsNull) (_boardScene, _boardCamera) = MapScene("CTL_CG_COLR");
            if (CurrentBoard.IsNull)
            {
                int index = board - AppearanceSwatch;
                string model = index switch { 0 => "ctl_cg_colr_skin", 1 => "ctl_cg_colr_hair", _ => "ctl_cg_colr_tatt" };
                DbId item = _boards[index] = PartyControl(model, _scene, _controls[board],
                    index < 2 ? "ctl_cg_btn_colw" : "ctl_cg_btn_col");
                ObjectSlots.JoinScene(item, Facade.ObjectShell(item), _boardScene, SceneDb.SceneFacade[_boardScene.Index]);
            }
            ShowNoteObject(CurrentBoard, true);
            if (!moved) return;
            int c = _camera.Index;
            DbCamera.SetViewPort(_boardCamera, SceneDb.CamViewX[c], SceneDb.CamViewY[c], SceneDb.CamViewW[c], SceneDb.CamViewH[c]);
            DbCamera.SetPosition(_boardCamera, DbCamera.PosOf(_camera));
            DbAnim.ComposeFor(SceneDb.CamObj[_boardCamera.Index]);
        }

        private void RequireAppearanceBoard()
        {
            if (_appearanceBoard < 0) return;
            DbId board = CurrentBoard;
            if (!SceneDb.Scenes.Valid(_boardScene) || !SceneDb.Cameras.Valid(_boardCamera) ||
                SceneDb.CamScene[_boardCamera.Index] != _boardScene || !SceneDb.Objects.Valid(board) ||
                SceneDb.ObjScene[board.Index] != _boardScene || !SceneDb.ObjVisible[board.Index] ||
                SceneDb.ObjAttachTo[board.Index] != _controls[_appearanceBoard])
                throw new InvalidOperationException("Stale CG_APPEARANCE palette.");
        }

        private bool WaitingForBoard()
        {
            RequireAppearanceBoard();
            int part = SheetPart(CurrentBoard, "plane");
            var image = SceneDb.PartTex(part, 0);
            var state = TexRegistry.StateOf(image);
            if (SceneDb.PartRecipe[part] >= 0 && SceneDb.PartEnabled[part])
            {
                if (DbGui.LastIssued == 0 && state == TexState.Loading) return true;
                if (state == TexState.Resident && TexRegistry.Resident(image)) return false;
            }
            throw new InvalidDataException($"Unavailable CG_APPEARANCE board {_appearanceBoard} image {TexRegistry.ResrefOf(image)} ({state}).");
        }

        private Vector4 AppearanceBoardBounds()
        {
            if (_appearanceBoard < 0) return default;
            HitFeed.Fold();
            int b = CurrentBoard.Index;
            Vector4 box = SheetBox(SceneDb.HitObjBMin[b], SceneDb.HitObjBMax[b]);
            box.X -= _extent.X;
            box.Y -= _extent.Y;
            return box;
        }

        private bool PickAppearanceBoard(int x, int y, out Vector3 hit) =>
            CastPanel(_boardScene, _boardCamera, x, y, out _, out hit) == CurrentBoard;

        internal Vector2 AppearanceColor(int x, int y)
        {
            RequireActive();
            if (!IsAppearance || !_placed || _presents == 0 || _requested || _appearanceBoard < 0 ||
                !PickAppearanceBoard(x, y, out var hit))
                throw new InvalidOperationException("Missing active CG_APPEARANCE board hit.");
            Vector3 delta = hit - SceneDb.ObjWorld[CurrentBoard.Index].Translation;
            return new(delta.X, delta.Y);
        }

        private int PickAppearance(DbId hit, Vector3 point)
        {
            if (hit.IsNull) return -1;
            if (hit == _controls[AppearanceFrame] || hit == _labels[CreationStatus] || hit == _panel)
            {
                DbId viewer = _controls[AppearanceFrame];
                Vector3 low = PanelHook(viewer, "charmodel"), high = PanelHook(viewer, "charmodeltop");
                if (point.X >= low.X && point.Y >= low.Y && point.X < high.X && point.Y < high.Y)
                    return AppearanceView;
                return hit == _panel ? AppearancePanel : AppearanceFrame;
            }
            int slot = Array.IndexOf(_controls, hit);
            return slot >= 0 ? slot : Array.IndexOf(_labels, hit);
        }

        private object AppearanceStats => new
        {
            preview = AppearancePreviewStats,
            board = _appearanceBoard < 0 ? null : new
            {
                slot = _appearanceBoard, scene = _boardScene.Value, camera = _boardCamera.Value,
                button = CurrentBoard.Value, parent = SceneDb.ObjAttachTo[CurrentBoard.Index].Value,
                model = SceneDb.ObjModel[CurrentBoard.Index]?.Name,
                recipe = SceneDb.PartRecipe[SheetPart(CurrentBoard, "plane")]
            },
            swatches = Enumerable.Range(AppearanceSwatch, 4).Select(slot =>
            {
                DbId button = _controls[slot];
                var state = ChoiceIconState(button);
                int part = state.Part;
                return new
                {
                    slot, button = button.Value, part, recipe = part < 0 ? -1 : SceneDb.PartRecipe[part],
                    texture = state.Id.Value, row = SwatchRow(part), resident = state.Resident, final = state.Final
                };
            }).ToArray()
        };

        private void ReleaseAppearance()
        {
            ReleaseAppearancePreview();
            _appearanceBoard = -1;
            foreach (var board in _boards)
                if (SceneDb.Objects.Valid(board)) DestroyModelObject(board);
            if (SceneDb.Cameras.Valid(_boardCamera)) DestroySceneCamera(_boardCamera);
            if (SceneDb.Scenes.Valid(_boardScene)) DestroyScene(_boardScene);
        }
    }
}
