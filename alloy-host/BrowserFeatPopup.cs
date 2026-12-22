using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int FeatInfo = 26, FeatGroup = 27, FeatPopupImage = 3, FeatPopupTitle = 4;
        private static readonly string?[] FeatInfoTags =
            ["CloseButton", null, null, null, "Title", null, "EditBox"];
        private static readonly string?[] FeatGroupTags =
            ["OkButton", "CancelButton", null, null, "TGuiLabel", null, "FeatsList"];

        private bool IsFeatPopup => Role is FeatInfo or FeatGroup;
        private bool IsScrollPopup => IsFeatPopup || Role is OkScroll or LevelSummary;
        private int _featGroupCount = -1, _featGroupSelected = -1;
        private DbId FeatText => _labels[CreationHelp];

        private void CreatePopupDocument(GffStruct source)
        {
            // Use the edit control from the active dialog and wrap everything except group choices.
            (_descriptionScene, _descriptionCamera) = MapScene(JournalName(source, "Obj_ResRef"));
            CreateText(CreationHelp, source, DescriptionBox);
            if (Role == FeatGroup) TextSlots.SetColorSelected(FeatText, 1, 1, 0, 1);
            else if (Role == FeatInfo) _ = JournalAnchor(_panel, "icon");
        }

        private void SetFeatPopupLabel(int slot, string value)
        {
            if (_requested) throw new InvalidOperationException("Already submitted Feats popup.");
            if (Role == FeatGroup)
            {
                if (slot != FeatPopupTitle || string.IsNullOrWhiteSpace(value))
                    throw new InvalidDataException("Invalid group caption.");
                // CloseLayoutFile leaves this unclaimed label unbounded.
                SetFreeOptionsCaption(_labels[slot], value, null);
                return;
            }
            if (slot == FeatPopupTitle)
            {
                SetDynamicField(_labels[slot], value, false);
                return;
            }
            if (slot == CreationHelp)
            {
                SetCreationHelp(CreationHelp, value);
                return;
            }
            // Same native icon attachment as CSpellInfoPanel in Examine.
            ref DbId image = ref _controls[FeatPopupImage];
            if (value.Length == 0)
            {
                if (!image.IsNull) DestroyModelObject(image);
                image = default;
                return;
            }
            if (value.Length > 16 || string.IsNullOrWhiteSpace(value) || !System.Text.Ascii.IsValid(value))
                throw new InvalidDataException("Invalid feat information icon.");
            if (image.IsNull) image = PartyControl("gui_icon_0x0l", _scene, _panel, "icon");
            if (ObjectTex.Replace(image, "gui_replace01", value, kind: TexKind.Plain) <= 0)
                throw new InvalidDataException("Missing feat information icon layer.");
        }

        private void BeginFeatGroup(int list, int count, int selected)
        {
            if (_requested || list != 0 || count < 0 || count > ushort.MaxValue || selected < -1 || selected >= count)
                throw new InvalidDataException("Invalid CG_FEATS_POPUP group.");
            _featGroupCount = count;
            _featGroupSelected = selected;
            _creationHelpMeasured = _railReady = false;
            _descriptionClip = default;
            _presents = _issued = 0;
            TextObjects.DeleteText(DescriptionDoc);
            if (count == 0) SetChooserDocument(FeatText, ReadOnlySpan<byte>.Empty, false);
        }

        private void AddFeatGroupRow(int index, string name)
        {
            // A custom feat may have an empty localized name. Keep its actual
            // line in CX so later picks still refer to the same feat IDs.
            if (_requested || index < 0 || index >= _featGroupCount || index != DescriptionDoc.LineCount)
                throw new InvalidDataException("Invalid or out-of-order feat group entry.");
            var bytes = WindowInputs.EncodeChat(name);
            TextSlots.AddLine(FeatText, bytes);
            if (TextSlots.GetTextLineCount(FeatText) != index + 1 || !TextSlots.GetTextLine(FeatText, index).SequenceEqual(bytes))
                throw new InvalidDataException("Incomplete feat group entry.");
            TextSlots.SetLineColor(FeatText, index, index == _featGroupSelected ? 1 : 0);
            if (index + 1 == _featGroupCount) TextSlots.RefreshDisplay(FeatText);
        }

        private void RequirePopupDocument()
        {
            if (Role == FeatGroup && (_featGroupCount < 0 || _featGroupCount > 0 && DescriptionDoc.LineCount != _featGroupCount) ||
                DescriptionDoc.LineCount == 0 || DescriptionStep <= 0 || DescriptionHeight <= 0)
                throw new InvalidOperationException("Missing or incomplete popup document.");
        }

        private Vector4 ScrollPopupWindow(int top, float sizeTime)
        {
            if (_requested || top < 0) throw new InvalidOperationException("Invalid popup scroll input.");
            RequirePopupDocument();
            _creationHelpMeasured = false;
            var metrics = MeasureDescription(top, sizeTime);
            _creationHelpMeasured = true;
            return metrics;
        }

        private object FeatPopupStats()
        {
            var doc = DescriptionDoc;
            var metrics = DocumentMetrics(doc, DescriptionStep, DescriptionHeight);
            DbId image = _controls[FeatPopupImage];
            var state = ChoiceIconState(image);
            int recipe = _presents > 0 && state.Resident && SceneDb.PartEnabled[state.Part] && !SceneDb.PartMerged[state.Part]
                ? SceneDb.PartRecipe[state.Part] : -1;
            return new
            {
                list = DescriptionBox.Value, model = SceneDb.ObjModel[DescriptionBox.Index]?.Name,
                scene = _descriptionScene.Value, camera = _descriptionCamera.Value,
                text = FeatText.Value, font = doc.Font?.Name, clipped = !_descriptionClip.IsEmpty,
                lines = doc.LineCount, vertices = doc.QuadVerts, inputBytes = EditSelect.Joined(doc).Length,
                count = Role == FeatGroup ? _featGroupCount : 0, selected = _featGroupSelected,
                selectionColor = _featGroupSelected < 0 ? -1 : TextSlots.GetLineColor(FeatText, _featGroupSelected),
                total = metrics.X, top = metrics.Y, step = metrics.Z, viewport = metrics.W,
                span = _descriptionSpan, rail = _descriptionRail.Stats,
                image = image.Value, imageModel = image.IsNull ? null : SceneDb.ObjModel[image.Index]?.Name,
                imageParent = image.IsNull ? 0u : SceneDb.ObjAttachTo[image.Index].Value,
                texture = state.Id.Value, resident = state.Resident, final = state.Final,
                icon = state.Id.IsNull ? "" : TexRegistry.ResrefOf(state.Id), recipe
            };
        }
    }
}
