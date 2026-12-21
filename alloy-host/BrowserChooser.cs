using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Chooser = 13, ChooserBox = 5, ChooserList = 8, ChooserStatus = 12, ChooserNotice = 13;
        private int _chooserPage = -1;

        internal bool IsChooser => Role == Chooser;

        private void CreateChooser()
        {
            GffStruct root = JournalGui(_catalog, "pre_playmod");
            string frame = JournalName(root, "Obj_ResRef");
            if (root.Get("Obj_Type")?.Integer != 3 || !frame.Equals("pnl_pre_playmod", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid installed character chooser.");

            (_scene, _camera) = MapScene(frame.ToUpperInvariant());
            _panel = PartyControl(frame, _scene);
            var children = JournalChildren(root);
            GffStruct list = Add(ChooserList, children, "ButtonList", 3, root, _panel);
            var nested = JournalChildren(list);
            GffStruct create = Add(0, children, "NewCharButton", 9, root, _panel);
            Add(1, nested, "CustomCharButton", 9, list, _controls[ChooserList]);
            Add(2, children, "DeleteCharButton", 9, root, _panel);
            Add(3, children, "PlayButton", 9, root, _panel);
            Add(4, children, "CancelButton", 9, root, _panel);
            GffStruct box = Add(ChooserBox, nested, "SaveGameBox", 2, list, _controls[ChooserList]);
            Add(6, JournalChildren(box), "SaveLabel", 5, box, _controls[ChooserBox]);
            Add(7, children, "Title", 5, root, _panel);

            // CPlayModulePanel adds the right-hand page and tabs after importing PRE_PLAYMOD.
            _listPage = PartyControl("ctl_playmod_page", _scene, _panel, "CharTab");
            _ = JournalAnchor(_listPage, "Pages");
            if (create.Get("Obj_Caption")?.Struct is not { } style)
                throw new InvalidDataException("Missing character chooser label style.");
            for (int slot = 9; slot <= 11; ++slot)
            {
                DbId tab = _controls[slot] = slot == 9
                    ? PartyControl("ctl_pre_btn_tab", _scene, _panel, "tabs")
                    : PartyControl("ctl_pre_btn_tab2", _scene, _controls[slot - 1], "next");
                SetScrollClip(tab, "uncheckedup");
                _refs[slot] = slot switch { 9 => 95, 10 => 94, _ => 96 };
                CreateStorePager(_labels[slot] = TextObjects.Create(_scene, 1), tab, style);
            }

            HitFeed.Fold();
            Vector4 rect = SheetBox(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMax[_panel.Index]);
            _extent = new(MathF.Round(rect.X), MathF.Round(rect.Y), MathF.Round(rect.Z), MathF.Round(rect.W));
            // NWNAnalog's local update and status messages sit immediately outside the original frame.
            CreateCharacterMessage(ChooserNotice, frame, style, _extent.Y - 28, 26, false);
            CreateCharacterMessage(ChooserStatus, frame, style, _extent.Y + _extent.W + 4, 45, true);
            _extent.Y -= 28;
            _extent.W += 28 + 4 + 45;
            MeasureChooserPage();
            InitializeChooserRows();

            GffStruct Add(int slot, Dictionary<string, GffStruct> records, string tag, int type,
                          GffStruct source, DbId owner)
            {
                if (!records.TryGetValue(tag, out var node) || node.Get("Obj_Type")?.Integer != type ||
                    !JournalName(source, "Obj_Tag").Equals(JournalName(node, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid character chooser control {tag}.");
                if (type != 5)
                {
                    owner = AttachBrowserControl(slot, node, owner);
                    if (type != 3) SetScrollClip(owner, type == 2 ? "uncheckedup" : "up");
                }
                if (type is 2 or 3) return node;
                if (node.Get("Obj_Caption")?.Struct is not { } caption ||
                    caption.Get("Obj_StrRef")?.Integer is not long reference || reference is < 0 or > int.MaxValue)
                    throw new InvalidDataException($"Missing character chooser caption {tag}.");
                _refs[slot] = (int)reference;
                bool wrap = slot == 6;
                DbId text = _labels[slot] = TextObjects.Create(_scene, wrap ? -1 : 1);
                ConfigureDialogText(text, node, caption, owner, type == 5, wrap);
                return node;
            }

        }

        private void CreateCharacterMessage(int slot, string frame, GffStruct style, float top, float height, bool wrap)
        {
            const float unit = TextObjects.UnitPerPixel;
            DbId text = _labels[slot] = TextObjects.Create(_scene, -1);
            if (text.IsNull || TextSlots.SetFont(text, JournalName(style, "AurString_Font")) < 0)
                throw new InvalidDataException("Missing character panel message font.");
            TextSlots.AttachToPart(text, _panel, JournalAnchor(_panel, frame), 1);
            if (TextSlots.SetPositionOffset(text, new(_extent.X * unit, -top * unit, .1f)) == 0)
                throw new InvalidOperationException("CX refused the character panel message position.");
            TextSlots.SetTextWrapping(text, wrap);
            TextSlots.SetAlignment(text, wrap ? 0 : .5f);
            TextSlots.SetMaxWidth(text, _extent.Z * unit);
            TextSlots.SetMaxHeight(text, height * unit);
            DbAnim.ComposeFor(text);
        }

        private void SetChooserLabel(int slot, string value)
        {
            if (_requested) throw new InvalidOperationException("Cannot change a submitted chooser label.");
            DbId text = _labels[slot];
            if (IsCreation ? slot == CreationStatus : slot is ChooserStatus or ChooserNotice)
            {
                if (value.Length == 0 && TextObjects.Of(text) is { LineCount: 0 })
                    TextSlots.SetText(text, ReadOnlySpan<byte>.Empty);
                SetStoreText(text, WindowInputs.EncodeChat(value), IsCreation || slot == ChooserStatus);
                return;
            }
            if (string.IsNullOrWhiteSpace(value)) throw new InvalidDataException($"Empty character chooser label {slot}.");
            SetStoreText(text, value, IsChooser && slot == 6);
        }

        private void RequireChooser()
        {
            Attached(_listPage, _panel);
            for (int slot = 0; slot < _controls.Length; ++slot)
            {
                DbId parent = slot switch
                {
                    1 or ChooserBox => _controls[ChooserList],
                    6 => _controls[ChooserBox],
                    10 or 11 => _controls[slot - 1],
                    _ => _panel
                };
                if (slot == ChooserList || IsButton(slot))
                {
                    Attached(_controls[slot], parent);
                    parent = _controls[slot];
                }
                if (slot is ChooserBox or ChooserList) continue;
                Attached(_labels[slot], parent);
                if (TextObjects.Of(_labels[slot])?.Font == null)
                    throw new InvalidOperationException($"Detached character chooser label {slot}.");
            }
            if (!SceneDb.Scenes.Valid(_chooserScene) || !SceneDb.Cameras.Valid(_chooserCamera) ||
                SceneDb.CamScene[_chooserCamera.Index] != _chooserScene)
                throw new InvalidOperationException("Stale character list camera.");

            void Attached(DbId id, DbId owner)
            {
                if (!SceneDb.Objects.Valid(id) || SceneDb.ObjScene[id.Index] != _scene || SceneDb.ObjAttachTo[id.Index] != owner)
                    throw new InvalidOperationException("Detached character chooser control.");
            }
        }

        internal void PlaceChooser(int x, int y, int pressed, int hover, int enabled, int checks, int page, int pages)
        {
            RequireActive();
            if (!IsChooser || _requested || pages != 0 || page is < 0 or > 2 || (checks & ~1) != 0 ||
                (enabled & ~(0x3f | (7 << 9) | (15 << 16))) != 0 || !Valid(pressed) || !Valid(hover))
                throw new InvalidDataException("Invalid character chooser state.");
            if (!_placed)
                for (int i = 0; i < _labels.Length; ++i)
                    if (!_labels[i].IsNull && TextObjects.Of(_labels[i]) is not { LineCount: > 0 })
                        throw new InvalidOperationException($"Missing character chooser label {i}.");

            PositionPanel(x, y, 0);
            PlaceRecord(x, y, page, pressed, enabled >> 16);
            if (page != 0) PlaceLobbyPage(x, y, page);
            for (int slot = 0; slot <= 11; ++slot)
            {
                if (!IsButton(slot)) continue;
                bool active = (enabled & (1 << slot)) != 0;
                string clip = slot == ChooserBox ? CheckClip(checks != 0, active && pressed == slot, active && hover == slot)
                    : !active ? "disabled" : slot >= 9 ? CheckClip(slot - 9 == page, pressed == slot, false)
                    : slot == pressed ? "down" : slot == hover ? "hilite" : "up";
                SetScrollClip(_controls[slot], clip);
            }
            _enabled = enabled;
            _checks = checks;
            _chooserPage = page;
            PlaceChooserRows(x, y, pressed, hover);
            if (!_placed) HitFeed.Fold();
            _placed = true;

            bool Valid(int slot) => slot == -1 || IsButton(slot) || page == 0 && slot is >= 16 and <= 19 ||
                page == 0 && slot >= RecordRowBase && slot - RecordRowBase < _recordRows.Count ||
                slot >= ChooserRowBase && slot - ChooserRowBase < _chooserCount;
        }

        private int PickChooser(int x, int y, DbId hit, int part)
        {
            int page = _chooserPage == 0 ? PickRecord(x, y) : PickLobbyPage(x, y, hit, part);
            if (page >= 0) return page;
            int picked = PickChooserRows(x, y, hit, part);
            if (picked >= 0) return picked;
            if (hit.IsNull) return -1;
            if (hit == _panel) return ListPanelSlot;
            if (hit == _labels[6]) return ChooserBox;
            int slot = Array.IndexOf(_controls, hit);
            return slot >= 0 ? slot : Array.IndexOf(_labels, hit);
        }

        private int PickChooserRows(int x, int y, DbId hit, int part)
        {
            int bar = _chooserRail.Pick(hit, part);
            if (bar >= 0) return bar == 0 ? 44 : 39 + bar;
            if (_chooserClip.Contains(x, y))
            {
                DbId row = CastPanel(_chooserScene, _chooserCamera, x, y, out _);
                if (!row.IsNull)
                {
                    if (IsDomains) return DomainHit(_chooserRows, row, false);
                    int index = _chooserRows.FindIndex(r => row == r.Button || row == r.Name || row == r.Caption || row == r.Image);
                    if (index < 0 && IsAssociate)
                    {
                        int helper = _chooserRows.FindIndex(r => row == r.Info);
                        if (helper >= 0 && SceneDb.ObjVisible[row.Index]) return AssociateInfo + helper;
                    }
                    if (index < 0 && IsSkillChoice)
                        for (int i = 0; i < _chooserRows.Count; ++i)
                        {
                            int child = SkillHit(_chooserRows[i], i, row);
                            if (child >= 0) return child;
                        }
                    if (index < 0) throw new InvalidOperationException("Unowned character row hit.");
                    return ChooserRowBase + index;
                }
            }
            return -1;
        }

        private void ReleaseChooser()
        {
            ReleaseLobbyPage();
            ReleaseRecord();
            ReleaseChooserRows();
            // The checkbox and custom action are both children of ButtonList.
            // Release them before the common browser teardown visits slot 8.
            foreach (int slot in new[] { 1, ChooserBox })
            {
                int caption = slot == ChooserBox ? 6 : slot;
                if (SceneDb.Objects.Valid(_labels[caption])) TextObjects.Destroy(_labels[caption]);
                _labels[caption] = default;
                if (SceneDb.Objects.Valid(_controls[slot])) DestroyModelObject(_controls[slot]);
                _controls[slot] = default;
            }
        }
    }
}
