using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Creation = 15, CreationTitle = 11, CreationGoldbar = 12, CreationStatus = 13;
        private const int CreationButtons = (1 << CreationTitle) - 1;
        private static readonly string[] CreationTags =
        [
            "AlignButton", "AbilitiesButton", "CancelButton", "ClassButton", "PlayButton", "PackagesButton",
            "PortraitButton", "RaceButton", "CustomizeButton", "ResetButton", "GenderButton", "TitleLabel", "ctl_cg_goldbar"
        ];
        private int _creationEncouraged;
        private bool IsCreation => Role == Creation;

        private const int Associate = 31, OkScroll = 32, AssociateInfo = 100000, AssociateNameLimit = 32;
        private const int AssociateMask = 15 | (15 << 16);
        private const string AssociateRowModel = "ctl_cg_btn_famil";
        private static readonly string?[] AssociateTags =
            ["OkButton", "CancelButton", "GenNameButton", "NameEditBox", "Title", "TGuiLabel", null, "FamListBox"];
        private static readonly string?[] OkScrollTags = ["OkButton", null, null, null, null, null, "editscroll"];
        private bool IsAssociate => Role == Associate;
        private bool AssociateSlot(int slot) => slot is FirstEdit or >= 16 and <= 19 ||
            slot >= AssociateInfo && slot - AssociateInfo < _chooserRows.Count ||
            slot >= RecordRowBase && slot - RecordRowBase < _recordRows.Count;

        private bool HasCreationRecord => IsCreation || IsAssociate;
        internal bool HasRecord => IsChooser || HasCreationRecord;

        private void CreateCreation()
        {
            GffStruct root = JournalGui(_catalog, "cg_main");
            string frame = JournalName(root, "Obj_ResRef");
            if (root.Get("Obj_Type")?.Integer != 3 || !frame.Equals("pnl_chr_genm", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid installed character creation panel.");
            (_scene, _camera) = MapScene(frame.ToUpperInvariant());
            _panel = PartyControl(frame, _scene);
            var children = JournalChildren(root);
            // The goldbar is a separate unscripted model attached to the root.
            Add(CreationGoldbar, 0);
            for (int slot = 0; slot < CreationTitle; ++slot) Add(slot, 9);
            GffStruct title = Add(CreationTitle, 5);
            HitFeed.Fold();
            Vector4 box = SheetBox(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMax[_panel.Index]);
            _extent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));

            // NWNAnalog publishes loading or failure text outside the installed controls.
            if (title.Get("Obj_Caption")?.Struct is not { } style)
                throw new InvalidDataException("Missing character creation title style.");
            CreateCharacterMessage(CreationStatus, frame, style, _extent.Y + _extent.W + 4, 45, true);
            _extent.W += 4 + 45;

            GffStruct Add(int slot, int type)
            {
                string tag = CreationTags[slot];
                if (!children.TryGetValue(tag, out var node) || node.Get("Obj_Type")?.Integer != type ||
                    !JournalName(root, "Obj_Tag").Equals(JournalName(node, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid character creation control {tag}.");
                DbId owner = type == 5 ? _panel : AttachBrowserControl(slot, node, _panel);
                if (type == 9) SetScrollClip(owner, "up");
                if (type != 0) CreateText(slot, node, owner);
                return node;
            }
        }

        internal void PlaceCreation(int x, int y, int pressed, int hover, int enabled, int encouraged)
        {
            RequireActive();
            if (!IsCreation || _requested || (enabled & ~(CreationButtons | (15 << 16))) != 0 ||
                (encouraged & ~CreationButtons) != 0 || !Valid(pressed) || !Valid(hover))
                throw new InvalidDataException("Invalid character creation state.");
            if (!_placed)
                for (int i = 0; i < _labels.Length; ++i)
                    if (i != CreationGoldbar && TextObjects.Of(_labels[i]) is not { LineCount: > 0 })
                        throw new InvalidOperationException($"Missing character creation label {i}.");

            PositionPanel(x, y, 0);
            PlaceRecord(x, y, 0, pressed, enabled >> 16);
            for (int slot = 0; slot < CreationTitle; ++slot)
            {
                int bit = 1 << slot;
                bool active = (enabled & bit) != 0;
                string clip = !active ? "disabled" : pressed == slot ? "down" : hover == slot ? "hilite" :
                    (encouraged & bit) != 0 ? "encouraged" : "up";
                SetScrollClip(_controls[slot], clip);
                if (!_placed || ((_enabled ^ enabled) & bit) != 0)
                {
                    float brightness = active ? 1 : .5f;
                    TextSlots.SetColorDefault(_labels[slot], brightness, brightness, brightness, 1);
                }
            }
            _enabled = enabled;
            _creationEncouraged = encouraged;
            if (!_placed) HitFeed.Fold();
            _placed = true;

            bool Valid(int slot) => slot == -1 || IsButton(slot) || slot is >= 16 and <= 19 ||
                slot >= RecordRowBase && slot - RecordRowBase < _recordRows.Count;
        }
    }
}
