using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Information = 34, Biography = 6, InformationVoices = 9;
        private const int InformationTitle = 10, InformationAgeLabel = 11, InformationFirstLabel = 12,
            InformationLastLabel = 13, InformationVoiceLabel = 14;
        private const int InformationMask = 0xff | (1 << InformationVoices);
        private bool IsInformation => Role == Information;

        // CG_CHAR_INFO nests the three single-line editors under DescEdit.
        // The labels attach to their respective editors, including SoundSetEdit.
        private static readonly string?[] InformationTags =
        [
            "OkButton", "CancelButton", "RandomButton", null, null, null, "DescEdit", "DeityButton",
            null, "SoundSetEdit", "Title"
        ];

        private void CreateInformationFields(int slot, GffStruct source)
        {
            var children = JournalChildren(source);
            if (slot == InformationVoices)
            {
                AddCaption(InformationVoiceLabel, "SoundSetLabel", source, _controls[slot]);
                InitializeChooserRows();
                return;
            }
            AddEdit(FirstEdit, "FirstNameEdit", InformationFirstLabel, "FirstNameLabel");
            AddEdit(FirstEdit + 1, "LastNameEdit", InformationLastLabel, "LastNameLabel");
            AddEdit(FirstEdit + 2, "AgeEdit", InformationAgeLabel, "AgeLabel");

            void AddEdit(int editSlot, string tag, int labelSlot, string label)
            {
                if (!children.TryGetValue(tag, out var field) || field.Get("Obj_Type")?.Integer != 8 ||
                    !JournalName(field, "Obj_Parent").Equals("DescEdit", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Missing CG_CHAR_INFO editor {tag}.");
                DbId edit = AttachBrowserControl(editSlot, field, _controls[Biography]);
                CreateText(editSlot, field, edit);
                AddCaption(labelSlot, label, field, edit);
            }

            void AddCaption(int labelSlot, string tag, GffStruct field, DbId owner)
            {
                if (!JournalChildren(field).TryGetValue(tag, out var caption) || caption.Get("Obj_Type")?.Integer != 5 ||
                    !JournalName(caption, "Obj_Parent").Equals(JournalName(field, "Obj_Tag"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Missing CG_CHAR_INFO caption {tag}.");
                CreateText(labelSlot, caption, owner);
            }
        }

        private DbId InformationCaptionParent(int slot) => _controls[slot switch
        {
            InformationFirstLabel => FirstEdit,
            InformationLastLabel => FirstEdit + 1,
            InformationAgeLabel => FirstEdit + 2,
            InformationVoiceLabel => InformationVoices,
            _ => throw new ArgumentOutOfRangeException(nameof(slot))
        }];

        private PanelEditor BiographyEditor => _editors[Biography - FirstEdit] ??
            throw new InvalidOperationException("Missing CG_CHAR_INFO biography.");

        // A negative-one top observes CX's own scroll after keyboard and caret
        // movement. Only an explicit user scroll sets a new pixel position.
        private Vector4 WindowBiography(int top, float sizeTime)
        {
            if (!IsInformation || _requested || top < -1 || DescriptionHeight <= 0)
                throw new InvalidOperationException("Invalid CG_CHAR_INFO biography layout.");
            _railReady = false;
            if (top >= 0) BiographyEditor.Input("scroll", "", top, 0);
            var metrics = BiographyEditor.Metrics();
            if (!(metrics.Z > 0)) throw new InvalidDataException("Missing CX biography font.");
            _descriptionSpan = _descriptionRail.Begin(_scene, _controls[Biography], sizeTime);
            return new(metrics.X, metrics.Y, metrics.Z, _descriptionSpan);
        }

        private void RailBiography(float time, float offset, string up, string down)
        {
            if (!IsInformation || _requested) throw new InvalidOperationException("Invalid CG_CHAR_INFO scrollbar.");
            SetDescriptionRail(time, offset, up, down);
        }

        private Vector4 BiographyBounds(int slot) => slot == 29
            ? ChooserViewport(_controls[Biography], true)
            : _descriptionRail.Bounds(_controls[Biography], slot switch { 54 => 1, 55 => 0, _ => slot - 48 });

        private object InformationStats()
        {
            var metrics = BiographyEditor.Metrics();
            var doc = DescriptionDoc;
            return new
            {
                voices = ChooserStats,
                biography = new
                {
                    editor = _controls[Biography].Value, text = _labels[Biography].Value,
                    focus = BiographyEditor.Focused, caret = EditSelect.CaretAt(doc), anchor = doc.SelAnchor,
                    lines = doc.LineCount, vertices = doc.QuadVerts,
                    top = metrics.Y, total = metrics.X, step = metrics.Z, viewport = DescriptionHeight,
                    span = _descriptionSpan, rail = _descriptionRail.Stats
                },
                editors = Enumerable.Range(FirstEdit, _editors.Length).Select(slot =>
                {
                    var document = TextObjects.Of(_labels[slot])!;
                    return new
                    {
                        slot, editor = _controls[slot].Value, text = _labels[slot].Value,
                        focus = _editors[slot - FirstEdit]?.Focused == true,
                        caret = EditSelect.CaretAt(document), anchor = document.SelAnchor,
                        lines = document.LineCount, vertices = document.QuadVerts
                    };
                }).ToArray()
            };
        }
    }
}
