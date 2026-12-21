using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Domains = 29, DomainAdd = 2000, DomainRemove = 3000;
        private const string DomainRowModel = "ctl_cg_btn_dom";
        private static readonly string?[] DomainTags =
            ["OkButton", "CancelButton", "RecommendButton", null, "Title", null, "DomainDesc", "DomainListBox"];
        private bool IsDomains => Role == Domains;

        // One set of models for the admitted physical 2DA rows. The list and
        // two DomainDesc hooks borrow those same controls as the draft changes.
        private readonly List<ChooserRow> _domainRows = new();
        private readonly List<ChooserRow> _domainChosen = new(2);
        private int _domainChosenIndex = -1;

        private void CreateDomainTitle(GffStruct source)
        {
            if (!JournalChildren(source).TryGetValue("DomainName", out var label) ||
                label.Get("Obj_Type")?.Integer != 5 ||
                !JournalName(source, "Obj_Tag").Equals(JournalName(label, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Missing CG_DOMAIN description title.");
            CreateText(CreationHelpTitle, label, DescriptionBox);
            _ = JournalAnchor(DescriptionBox, "domain1");
            _ = JournalAnchor(DescriptionBox, "domain2");
        }

        private void AddDomain(int index, int id, string name, string icon)
        {
            if (_requested || index != _domainRows.Count || index >= _chooserCount ||
                id is < 0 or >= byte.MaxValue || index != 0 && id <= _domainRows[^1].DomainId)
                throw new InvalidDataException("Invalid physical domain row.");
            AddChooserControl(ChoiceModel, ChooserListBox, _chooserScene, _chooserRows, SheetRowChain,
                true, name, "", "", icon);
            var row = _chooserRows[^1];
            row.DomainId = id;
            _domainRows.Add(row);
        }

        private void AttachDomainControls(ChooserRow row, string name)
        {
            var label = row.Name = TextObjects.Create(_chooserScene, 1);
            if (label.IsNull || TextSlots.SetFont(label, _choiceFont) < 0)
                throw new InvalidDataException("Missing domain name font.");
            TextSlots.AttachToPart(label, row.Button, JournalAnchor(row.Button, "text"), 1);
            TextSlots.SetAlignment(label, 0);
            TextSlots.SetAlignmentVertical(label, .5f);
            TextSlots.SetTextWrapping(label, false);
            if (name.Length == 0) SetDynamicField(label, name, false);
            else SetFreeOptionsCaption(label, name, null);
            row.Arrow = PartyControl("ctl_cg_btn_right", _chooserScene, row.Button, "addremovebutton");
            row.Remove = PartyControl("ctl_cg_btn_left", _chooserScene, row.Button, "addremovebutton");
            PoseDomainArrows(row, -1, false);
        }

        private static void PoseDomainArrows(ChooserRow row, int pressed, bool chosen)
        {
            ShowNoteObject(row.Arrow, !chosen);
            ShowNoteObject(row.Remove, chosen);
            SetArrowPose(row.Arrow, !chosen && pressed == DomainAdd + row.DomainId);
            SetArrowPose(row.Remove, chosen && pressed == DomainRemove + row.DomainId);
        }

        private void PlaceDomains(int first, int second, int availableIndex, int chosenIndex, int pressed, int hover)
        {
            int count = first == -1 ? 0 : second == -1 ? 1 : 2;
            if (_chooserCount != _chooserRows.Count || _domainRows.Count != _chooserRows.Count + _domainChosen.Count ||
                first < -1 || second < -1 || second >= 0 && (first < 0 || first == second) ||
                availableIndex < -1 || availableIndex >= _domainRows.Count - count ||
                chosenIndex < -1 || chosenIndex >= count || availableIndex >= 0 && chosenIndex >= 0)
                throw new InvalidDataException("Invalid domain membership or selection.");

            if (_domainChosen.Count != count || count > 0 && _domainChosen[0].DomainId != first ||
                count > 1 && _domainChosen[1].DomainId != second)
            {
                var one = Member(first);
                var two = Member(second);
                // Break the old 'next' links before moving a row into an earlier slot.
                foreach (var row in _domainRows) ObjectSlots.Detach(row.Button);
                _domainChosen.Clear();
                if (one != null) _domainChosen.Add(one);
                if (two != null) _domainChosen.Add(two);
                _chooserRows.Clear();
                foreach (var row in _domainRows)
                    if (row != one && row != two) _chooserRows.Add(row);
                _chooserCount = _chooserRows.Count;
                _chooserMeasured = _chooserReady = false;
                _chooserClip = default;
                _presents = _issued = 0;

                for (int i = 0; i < _domainChosen.Count; ++i)
                    MoveDomain(_domainChosen[i], _scene, DescriptionBox, i == 0 ? "domain1" : "domain2");
                for (int i = 0; i < _chooserRows.Count; ++i)
                {
                    DbId parent = i == 0 ? ChooserListBox : _chooserRows[i - 1].Button;
                    MoveDomain(_chooserRows[i], _chooserScene, parent, i == 0 ? "listitem" : "next",
                        i != 0 && i % SheetRowChain == 0);
                }
            }
            _chooserSelected = availableIndex;
            _domainChosenIndex = chosenIndex;
            PoseChooserRows(_domainChosen, DescriptionBox, _scene, SheetRowChain, chosenIndex, pressed, hover);

            ChooserRow? Member(int id) => id == -1 ? null : _domainRows.Find(r => r.DomainId == id)
                ?? throw new InvalidDataException("Unpublished domain choice.");
        }

        private static void MoveDomain(ChooserRow row, DbId scene, DbId parent, string hook, bool newChain = false)
        {
            var shell = Facade.ObjectShell(row.Button);
            if (newChain)
            {
                DbAnim.PartGetWorld(SheetPart(parent, hook), out var position, out var rotation);
                MapPose(row.Button, position, rotation);
            }
            else ObjectSlots.AttachAt(row.Button, shell, parent, JournalAnchor(parent, hook), ObjectSlots.Mode(0));
            // The viewport and panel are separate native scenes. Let CX carry
            // attached models, then move the shell-less StringGob with its owner.
            ObjectSlots.JoinScene(row.Button, shell, scene, SceneDb.SceneFacade[scene.Index]);
            DbId before = SceneDb.ObjScene[row.Name.Index];
            if (before != scene)
            {
                if (!DbScene.Leave(before, row.Name)) throw new InvalidOperationException("Detached domain name.");
                DbScene.Join(scene, row.Name);
            }
            DbAnim.ComposeFor(row.Button);
            DbAnim.ComposeFor(row.Name);
        }

        private DbId DomainControl(int slot)
        {
            if (slot < ChooserRowBase) return default;
            int start = slot >= DomainRemove ? DomainRemove : slot >= DomainAdd ? DomainAdd : ChooserRowBase;
            var row = _domainRows.Find(r => r.DomainId == slot - start);
            if (row == null) return default;
            return start == DomainRemove ? row.Remove : start == DomainAdd ? row.Arrow : row.Button;
        }

        private Vector4 DomainBounds(int slot)
        {
            var control = DomainControl(slot);
            if (!_chooserMeasured || control.IsNull) throw new ArgumentOutOfRangeException(nameof(slot));
            int index = control.Index;
            if (!SceneDb.ObjVisible[index]) return default;
            return SceneDb.ObjScene[index] == _scene
                ? SheetBox(SceneDb.HitObjBMin[index], SceneDb.HitObjBMax[index])
                : ChooserControlBounds(control, _chooserTop, ChooserViewport());
        }

        private static int DomainHit(List<ChooserRow> rows, DbId hit, bool chosen)
        {
            foreach (var row in rows)
            {
                if (hit == row.Button || hit == row.Name || hit == row.Image) return ChooserRowBase + row.DomainId;
                if (hit == (chosen ? row.Remove : row.Arrow)) return (chosen ? DomainRemove : DomainAdd) + row.DomainId;
            }
            return -1;
        }
    }
}
