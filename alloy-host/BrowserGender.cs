using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Gender = 16, GenderHelpTitle = 5, GenderHelp = 6;
        private static readonly string?[] GenderTags =
            ["MaleButton", "FemaleButton", "OkButton", "CancelButton", "Title", null, "HelpBox"];
        internal bool IsGender => Role == Gender;
        private bool _genderMeasured;

        private void CreateGenderHelp(GffStruct source)
        {
            if (source.Get("Obj_Caption")?.Struct is not { } style)
                throw new InvalidDataException("Missing CG_SEX help text style.");
            string font = JournalName(style, "AurString_Font");
            DbId title = _labels[GenderHelpTitle] = TextObjects.Create(_scene, 1);
            if (title.IsNull || TextSlots.SetFont(title, font) < 0 ||
                TextSlots.AttachCornersToObjects(title, DescriptionBox, "title0", "title1") == 0 ||
                TextObjects.Of(title) is not { MaxWidth: > 0, MaxHeight: > 0 })
                throw new InvalidDataException("Missing CG_SEX help title anchors or font.");
            TextSlots.SetAlignment(title, JournalNumber(style, "AurString_AlignH"));
            TextSlots.SetAlignmentVertical(title, .5f);
            TextSlots.SetTextWrapping(title, false);
            TextSlots.SetColorDefault(title, JournalNumber(style, "AurString_ColorR"), JournalNumber(style, "AurString_ColorG"),
                JournalNumber(style, "AurString_ColorB"), JournalNumber(style, "AurString_ColorA"));
            (_descriptionScene, _descriptionCamera) = MapScene(JournalName(source, "Obj_ResRef"));
            DbId body = _labels[GenderHelp] = TextObjects.Create(_descriptionScene, -1);
            AttachChooserDocument(body, DescriptionBox, font);
        }

        private void SetGenderHelp(int slot, string value)
        {
            if (_requested || string.IsNullOrWhiteSpace(value))
                throw new InvalidOperationException("Empty or already submitted CG_SEX help.");
            var bytes = WindowInputs.EncodeChat(value);
            if (slot == GenderHelpTitle)
                SetStoreText(_labels[slot], bytes, false);
            else
            {
                _genderMeasured = _railReady = false;
                SetChooserDocument(_labels[slot], bytes, false);
            }
        }

        internal Vector4 GenderWindow(int top, float sizeTime)
        {
            RequireActive();
            if (!IsGender || _requested || top < 0 || DescriptionDoc.LineCount <= 0 ||
                DescriptionStep <= 0 || DescriptionHeight <= 0)
                throw new InvalidOperationException("Missing or invalid CG_SEX help document.");
            _genderMeasured = false;
            var metrics = MeasureDescription(top, sizeTime);
            _genderMeasured = true;
            return metrics;
        }

        internal void SetGenderRail(float time, float offset, string up, string down)
        {
            RequireActive();
            if (!IsGender || _requested || !_genderMeasured)
                throw new InvalidOperationException("Missing CG_SEX help scroll measurement.");
            SetDescriptionRail(time, offset, up, down);
        }
    }
}
