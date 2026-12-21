using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Gender = 16, CreationHelpTitle = 5, CreationHelp = 6;
        private static readonly string?[] GenderTags =
            ["MaleButton", "FemaleButton", "OkButton", "CancelButton", "Title", null, "HelpBox"];
        private bool IsGender => Role == Gender;
        private const int Alignment = 21, School = 30, FirstRadio = 16, LastRadio = FirstRadio + 8;
        private const int RadioButtons = 7 | (0x1ff << FirstRadio);
        private static readonly string?[] AlignmentTags =
        [
            "OkButton", "CancelButton", "RecommendButton", null, "Title", null, "HelpEdit",
            .. new string?[FirstRadio - CreationHelp - 1],
            "LGButton", "LNButton", "LEButton", "NGButton", "TNButton", "NEButton", "CGButton", "CNButton", "CEButton"
        ];
        private static readonly string?[] SchoolTags =
        [
            "OkButton", "CancelButton", "RecommendButton", null, "Title", null, "HelpBox",
            .. new string?[FirstRadio - CreationHelp - 1],
            "General", "Abjuration", "Conjuration", "Divination", "Enchantment", "Evocation", "Illusion",
            "Necromancy", "Transmutation"
        ];
        private bool HasRadioChoices => Role is Alignment or School;
        internal bool HasCreationHelp => IsGender || HasRadioChoices || IsAttributes || HasChoiceList && !IsAssociate;
        private bool _creationHelpMeasured;

        private void CreateCreationHelp(GffStruct source)
        {
            if (source.Get("Obj_Caption")?.Struct is not { } style)
                throw new InvalidDataException("Missing character creation help text style.");
            string font = JournalName(style, "AurString_Font");
            if (IsDomains) CreateDomainTitle(source);
            else CreateHelpTitle(style, font);
            (_descriptionScene, _descriptionCamera) = MapScene(JournalName(source, "Obj_ResRef"));
            DbId body = _labels[CreationHelp] = TextObjects.Create(_descriptionScene, -1);
            AttachChooserDocument(body, DescriptionBox, font);
        }

        private void CreateHelpTitle(GffStruct style, string font)
        {
            DbId title = _labels[CreationHelpTitle] = TextObjects.Create(_scene, 1);
            if (title.IsNull || TextSlots.SetFont(title, font) < 0 ||
                TextSlots.AttachCornersToObjects(title, DescriptionBox, "title0", "title1") == 0 ||
                TextObjects.Of(title) is not { MaxWidth: > 0, MaxHeight: > 0 })
                throw new InvalidDataException("Missing character creation help title anchors or font.");
            TextSlots.SetAlignment(title, JournalNumber(style, "AurString_AlignH"));
            TextSlots.SetAlignmentVertical(title, IsGender || IsSkillChoice ? .5f : JournalNumber(style, "AurString_AlignV"));
            TextSlots.SetTextWrapping(title, false);
            TextSlots.SetColorDefault(title, JournalNumber(style, "AurString_ColorR"), JournalNumber(style, "AurString_ColorG"),
                JournalNumber(style, "AurString_ColorB"), JournalNumber(style, "AurString_ColorA"));
        }

        private void SetCreationHelp(int slot, string value)
        {
            if (_requested || IsGender && string.IsNullOrWhiteSpace(value))
                throw new InvalidOperationException("Invalid or already submitted character creation help.");
            var bytes = WindowInputs.EncodeChat(value);
            if (slot == CreationHelpTitle)
            {
                if (bytes.Length == 0 && TextObjects.Of(_labels[slot]) is { LineCount: 0 })
                    TextSlots.SetText(_labels[slot], bytes);
                SetStoreText(_labels[slot], bytes, false);
            }
            else
            {
                _creationHelpMeasured = _railReady = false;
                SetChooserDocument(_labels[slot], bytes, false);
            }
        }

        internal Vector4 CreationHelpWindow(int top, float sizeTime)
        {
            RequireActive();
            if (!HasCreationHelp || _requested || top < 0 || DescriptionDoc.LineCount <= 0 ||
                DescriptionStep <= 0 || DescriptionHeight <= 0)
                throw new InvalidOperationException("Missing or invalid character creation help document.");
            _creationHelpMeasured = false;
            var metrics = MeasureDescription(top, sizeTime);
            _creationHelpMeasured = true;
            return metrics;
        }

        internal void SetCreationHelpRail(float time, float offset, string up, string down)
        {
            RequireActive();
            if (!HasCreationHelp || _requested || !_creationHelpMeasured)
                throw new InvalidOperationException("Missing character creation help scroll measurement.");
            SetDescriptionRail(time, offset, up, down);
        }
    }
}
