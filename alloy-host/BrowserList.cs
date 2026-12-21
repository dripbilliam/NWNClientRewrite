using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Internet = 8, History = 9, Favorites = 10;
        private const int ListPageSlot = 64, ListPanelSlot = 65;
        private static readonly string[] ListTabs = ["tab0", "tab2", "tab3"];
        private static readonly string[] ListHeaders =
            ["SrvNameButton", "ModNameButton", "PlayersButton", "LevelsButton", "PvPButton", "SyncButton"];
        private static readonly string[] ListActions =
            ["SrvDetailsButton", "DirConnectButton", "ConnectButton", "CancelButton"];
        private static readonly string[] ListColumns =
            ["CTL_SERVERLIST", "ModuleNameList", "PlayerList", "LevelList", "PvPList", "SyncList"];
        private static readonly string[] ListChecks = ["HideLocal", "HideServer", "HidePasswords"];
        private static readonly string[] ListCaptions = ["LocalLabel", "ServerLabel", "PasswordLabel"];

        private DbId _listPage;
        private GffStruct[] _listSources = [];
        private int _listSort = -1, _listPages;
        private bool IsList => Role is Internet or History or Favorites;

        private void CreateList()
        {
            GffStruct panel = JournalGui(_catalog, "serverlist_panel");
            GffStruct page = JournalGui(_catalog, Role switch
            {
                Internet => "serverlist_page1",
                History => "serverlist_page3",
                Favorites => "serverlist_page4",
                _ => throw new InvalidOperationException("Invalid server-list role.")
            });
            string frameName = JournalName(panel, "Obj_ResRef"), pageName = JournalName(page, "Obj_ResRef");
            if (panel.Get("Obj_Type")?.Integer != 3 || page.Get("Obj_Type")?.Integer != 3 ||
                !frameName.Equals("pnl_srv_lst", StringComparison.OrdinalIgnoreCase) ||
                !pageName.Equals(Role == Internet ? "pnl_srv_page1" : "pnl_srv_page2", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Missing installed server-list panel or page.");

            (_scene, _camera) = MapScene(frameName.ToUpperInvariant());
            _panel = PartyControl(frameName, _scene);
            _listPage = PartyControl(pageName, _scene, _panel, "pages");
            _listSources = new GffStruct[_controls.Length];
            var tabs = JournalChildren(panel);
            var items = JournalChildren(page);

            // The active pages have sparse tab tags. The five additional
            // columns belong to CTL_SERVERLIST, not to the page itself.
            for (int i = 0; i < ListTabs.Length; i++)
                Add(i, ListTabs[i], 9, tabs, panel, _panel);
            for (int i = 0; i < ListHeaders.Length; i++)
                Add(3 + i, ListHeaders[i], 9, items, page, _listPage);
            for (int i = 0; i < ListActions.Length; i++)
                Add(9 + i, ListActions[i], 9, items, page, _listPage);
            Add(13, Role == Favorites ? "RmFavoriteButton" : "FavoritesButton", 9, items, page, _listPage);
            Add(28, ListColumns[0], 8, items, page, _listPage);
            var columns = JournalChildren(_listSources[28]);
            for (int i = 1; i < ListColumns.Length; i++)
                Add(28 + i, ListColumns[i], 8, columns, _listSources[28], _controls[28]);

            if (Role == Internet)
            {
                Add(14, "FiltersButton", 9, items, page, _listPage);
                Add(23, "TGuiLabel", 5, items, page, _listPage);
                Add(24, "TGuiLabel1", 5, items, page, _listPage);
                for (int i = 0; i < ListChecks.Length; i++)
                {
                    Add(15 + i, ListChecks[i], 2, items, page, _listPage);
                    GffStruct box = _listSources[15 + i];
                    Add(25 + i, ListCaptions[i], 5, JournalChildren(box), box, _controls[15 + i]);
                }
                Add(34, "GameTypeList", 8, items, page, _listPage);
                Add(35, "FilterList", 8, items, page, _listPage);
            }

            HitFeed.Fold();
            Vector4 rect = SheetBox(Vector3.Min(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMin[_listPage.Index]),
                                    Vector3.Max(SceneDb.HitObjBMax[_panel.Index], SceneDb.HitObjBMax[_listPage.Index]));
            _extent = new(MathF.Round(rect.X), MathF.Round(rect.Y), MathF.Round(rect.Z), MathF.Round(rect.W));
            AddListExtras(frameName);
            InitializeListRows();

            void Add(int slot, string tag, int type, Dictionary<string, GffStruct> children, GffStruct owner, DbId parent)
            {
                if (!children.TryGetValue(tag, out var node) || node.Get("Obj_Type")?.Integer != type ||
                    !JournalName(owner, "Obj_Tag").Equals(JournalName(node, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Missing server-list control {tag}.");
                _listSources[slot] = node;
                if (type != 5)
                {
                    parent = AttachBrowserControl(slot, node, parent);
                    if (type == 8) return;
                    SetScrollClip(parent, type == 2 || slot < 9 ? "uncheckedup" : "up");
                    if (type == 2) return;
                }
                if (node.Get("Obj_Caption")?.Struct is not { } caption ||
                    caption.Get("Obj_StrRef")?.Integer is not long reference || reference is < 0 or > int.MaxValue)
                    throw new InvalidDataException($"Invalid server-list caption {tag}.");
                _refs[slot] = (int)reference;
                bool wrap = slot is >= 25 and <= 27;
                DbId label = _labels[slot] = TextObjects.Create(_scene, wrap ? -1 : 1);
                // The installed server buttons have one central "text" hook.
                if (type == 9) CreateStorePager(label, parent, caption);
                else ConfigureDialogText(label, node, caption, parent, true, wrap);
            }
        }

        private void AddListExtras(string frameName)
        {
            // NWNAnalog owns paging and status below the page. The header has
            // a clear space either side of the three installed tab controls.
            const float unit = TextObjects.UnitPerPixel;
            int anchor = JournalAnchor(_panel, frameName);
            GffStruct direct = _listSources[10];
            if (direct.Get("Obj_Caption")?.Struct is not { } caption)
                throw new InvalidDataException("Missing server-list button style.");
            string button = JournalName(direct, "Obj_ResRef");
            float bottom = _extent.Y + _extent.W;
            float pagerHeight = AddButton(18, button, false, bottom + 40);
            AddButton(19, button, true, bottom + 40);
            if (Role == Internet) AddButton(20, "ctl_btn_pre_116", false, _extent.Y);
            AddButton(21, "ctl_btn_pre_176", true, _extent.Y);

            DbId status = _labels[Status] = TextObjects.Create(_scene, -1);
            if (status.IsNull || TextSlots.SetFont(status, JournalName(caption, "AurString_Font")) < 0)
                throw new InvalidDataException("Missing server-list status font.");
            TextSlots.AttachToPart(status, _panel, anchor, 1);
            if (TextSlots.SetPositionOffset(status, new(_extent.X * unit, -(bottom + 5) * unit, .1f)) == 0)
                throw new InvalidOperationException("CX refused the server-list status placement.");
            TextSlots.SetTextWrapping(status, true);
            TextSlots.SetMaxWidth(status, _extent.Z * unit);
            TextSlots.SetMaxHeight(status, 35 * unit);
            DbAnim.ComposeFor(status);
            _extent.W += 40 + MathF.Ceiling(pagerHeight);

            float AddButton(int slot, string model, bool right, float y)
            {
                DbId control = _controls[slot] = PartyControl(model, _scene);
                ObjectSlots.AttachAt(control, Facade.ObjectShell(control), _panel, anchor, SceneDb.AttachTranslate);
                SetScrollClip(control, "up");
                DbAnim.ComposeFor(control);
                HitFeed.Fold();
                Vector4 box = SheetBox(SceneDb.HitObjBMin[control.Index], SceneDb.HitObjBMax[control.Index]);
                float x = right ? _extent.X + _extent.Z - box.Z : _extent.X;
                if (TextSlots.SetPositionOffset(control, new((x - box.X) * unit, (box.Y - y) * unit,
                    JournalNumber(direct, "Obj_Z"))) == 0)
                    throw new InvalidOperationException($"CX refused browser button placement {slot}.");
                DbAnim.ComposeFor(control);
                DbId label = _labels[slot] = TextObjects.Create(_scene, 1);
                if (slot < 20) CreateStorePager(label, control, caption);
                else ConfigureDialogText(label, direct, caption, control, false, false);
                return box.W;
            }
        }

        private void RequireList()
        {
            Attached(_listPage, _panel);
            for (int i = 0; i < _controls.Length; ++i)
            {
                if (Role != Internet && i is (>= 14 and <= 17 or 20 or >= 23 and <= 27 or >= 34)) continue;
                DbId parent = i switch
                {
                    < 3 or >= 18 and <= 22 => _panel,
                    >= 25 and <= 27 => _controls[i - 10],
                    >= 29 and <= 33 => _controls[28],
                    _ => _listPage
                };
                if (i < Status || i >= 28)
                {
                    Attached(_controls[i], parent);
                    parent = _controls[i];
                }
                if (i is >= 15 and <= 17 or >= 28) continue;
                Attached(_labels[i], parent);
                if (TextObjects.Of(_labels[i])?.Font == null)
                    throw new InvalidOperationException($"Detached server-list caption {i}.");
            }
            RequireListRows();

            void Attached(DbId obj, DbId parent)
            {
                if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != _scene ||
                    SceneDb.ObjAttachTo[obj.Index] != parent)
                    throw new InvalidOperationException("Detached server-list control.");
            }
        }

        private void SetListLabel(int slot, string value)
        {
            DbId id = _labels[slot];
            if (slot == Status)
            {
                if (value.Length == 0 && TextObjects.Of(id) is { LineCount: 0 })
                    TextSlots.SetText(id, ReadOnlySpan<byte>.Empty);
            }
            else if (string.IsNullOrWhiteSpace(value))
                throw new InvalidDataException($"Empty server-list caption {slot}.");
            if (slot is 21 or Status) SetStoreText(id, WindowInputs.EncodeChat(value), slot == Status);
            else SetStoreText(id, value, slot is >= 25 and <= 27);
        }

        internal void PlaceList(int x, int y, int pressed, int hover, int enabled, int checks, int sort, int pages)
        {
            RequireActive();
            if (!IsList || _requested || pages < 0 || sort is < -1 or > 5 ||
                (checks & ~(Role == Internet ? 7 : 0)) != 0 ||
                (enabled >> Status) != 0 ||
                pressed != -1 && !IsButton(pressed) || hover != -1 && !IsButton(hover))
                throw new InvalidDataException("Invalid server-list control state.");
            if (!_placed)
                for (int slot = 0; slot < _labels.Length; ++slot)
                    if (!_labels[slot].IsNull && TextObjects.Of(_labels[slot]) is not { LineCount: > 0 })
                        throw new InvalidOperationException($"Missing server-list publication {slot}.");

            PositionPanel(x, y, 0);
            for (int i = 0; i < Status; ++i)
            {
                bool active = (enabled & (1 << i)) != 0;
                if (!IsButton(i))
                {
                    if (active) throw new InvalidDataException($"Absent server-list button {i}.");
                    continue;
                }
                if (i is 18 or 19)
                {
                    ShowNoteObject(_controls[i], pages > 1);
                    ShowNoteObject(_labels[i], pages > 1);
                    if (pages <= 1) continue;
                }
                string clip;
                if (i is >= 15 and <= 17)
                {
                    // ctl_btn_xch has no disabled pair. Preserve the server
                    // setting while gameplay blocks input to the control.
                    bool tick = (checks & (1 << (i - 15))) != 0;
                    clip = CheckClip(tick, active && pressed == i, active && hover == i);
                }
                else if (!active) clip = "disabled";
                else if (i < 9)
                {
                    bool selected = i < 3 ? Role - Internet == i : sort == i - 3;
                    clip = CheckClip(selected, pressed == i, false);
                }
                else clip = pressed == i ? "down" : hover == i ? "hilite" : "up";
                SetScrollClip(_controls[i], clip);
            }
            _enabled = enabled;
            _checks = checks;
            _listSort = sort;
            _listPages = pages;
            PlaceListRows(x, y);
            if (!_placed) HitFeed.Fold();
            _placed = true;
        }

        private Vector4 ListBounds(int slot)
        {
            if (slot is >= 28 and <= 35 or >= 40 and <= 57 or >= 100)
                return ListRowBounds(slot);
            if (slot == ListPageSlot)
                return SheetBox(SceneDb.HitObjBMin[_listPage.Index], SceneDb.HitObjBMax[_listPage.Index]);
            throw new ArgumentOutOfRangeException(nameof(slot));
        }

        private int PickList(int x, int y, DbId hit, int part)
        {
            int row = PickListRow(x, y, hit, part);
            if (row >= 0) return row;
            if (hit.IsNull) return -1;
            if (hit == _panel) return ListPanelSlot;
            if (hit == _listPage) return ListPageSlot;
            int slot = Array.IndexOf(_controls, hit);
            if (slot < 0) slot = Array.IndexOf(_labels, hit);
            return slot is >= 25 and <= 27 ? slot - 10 : slot;
        }
    }
}
