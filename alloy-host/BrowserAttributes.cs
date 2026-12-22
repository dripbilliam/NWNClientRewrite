using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Attributes = 22, AttributeGroup = 3, AttributePoints = 7, AttributeName = 9,
            AttributeDown = 15, AttributeUp = 21, AttributeCost = 27, AttributeCostLabel = 28, AttributeValue = 32, AttributeCount = 6;
        private const int AttributeButtons = 7 | (0x3ffff << AttributeName);
        private bool IsAttributes => Role == Attributes;
        private static readonly string?[] AttributeTags =
        [
            "OkButton", "CancelButton", "RecommendButton", "CTL_CG_LSTBXAT", "Title", null, "HelpEdit", null, null,
            "StrLabel", "DexLabel", "ConLabel", "IntLabel", "WisLabel", "ChaLabel",
            .. new string?[AttributeCostLabel - AttributeDown], "TGuiLabel11", null, "TGuiLabel1"
        ];

        private static bool AttributeNumber(int slot) =>
            slot is AttributePoints or AttributeCost or >= AttributeValue and < AttributeValue + AttributeCount;

        private static bool AttributeHelpHit(int slot) =>
            slot is 4 or >= AttributeName and < AttributeDown or >= AttributeValue and < AttributeValue + AttributeCount;

        private DbId AttributeParent(int slot) => slot switch
        {
            AttributePoints or AttributeCost => _controls[AttributeGroup],
            >= AttributeDown and < AttributeUp => _controls[AttributeName + slot - AttributeDown],
            >= AttributeUp and < AttributeCost => _controls[AttributeName + slot - AttributeUp],
            >= AttributeValue and < AttributeValue + AttributeCount => _controls[AttributeName + slot - AttributeValue],
            _ => _panel
        };

        private void CreateAttributeGroup(int slot, GffStruct source, DbId parent)
        {
            string tag = JournalName(source, "Obj_Tag");
            var children = JournalChildren(source);
            if (slot == AttributeGroup)
            {
                Box(AttributePoints, "PointsEdit");
                // CG_LEVUP_ATTRIB supplies only the remaining point.
                if (!_levelUp) Box(AttributeCost, "CostEdit");
                return;
            }

            // CGuiCharGenLabel uses the authored static row mesh and a single
            // text anchor. Only the two attached arrows have button poses.
            AnchorCaption(slot, source, parent);
            string prefix = tag[..^"Label".Length];
            int index = slot - AttributeName;
            Arrow(AttributeDown + index, prefix + "DownButton");
            Arrow(AttributeUp + index, prefix + "UpButton");
            var number = Child(prefix + "Edit", 5);
            if (number.Get("Obj_Caption")?.Struct is not { } style)
                throw new InvalidDataException("Missing CX ability value style.");
            DbId label = _labels[AttributeValue + index] = TextObjects.Create(_scene, 1);
            ConfigureDialogText(label, number, style, parent, true, false);

            GffStruct Child(string name, int type)
            {
                if (!children.TryGetValue(name, out var child) || child.Get("Obj_Type")?.Integer != type ||
                    !tag.Equals(JournalName(child, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid CG_ATTRIBUTES child {name}.");
                return child;
            }

            void Arrow(int at, string name)
            {
                DbId arrow = AttachBrowserControl(at, Child(name, 1), parent);
                SetScrollClip(arrow, "up");
            }

            void Box(int at, string name)
            {
                var box = Child(name, 9);
                AnchorCaption(at, box, AttachBrowserControl(at, box, parent));
            }

        }

        // CG_ATTRIBUTES, CG_SPELLS and CG_SCHOOL have captions on a single text hook.
        private void AnchorCaption(int at, GffStruct control, DbId owner)
        {
            bool dynamicValue = IsAttributes && AttributeNumber(at);
            if (control.Get("Obj_Caption")?.Struct is not { } caption ||
                caption.Get("Obj_StrRef")?.Integer is not long reference ||
                (dynamicValue ? reference != uint.MaxValue : reference is < 0 or > int.MaxValue))
                throw new InvalidDataException("Invalid character creation caption.");
            if (!dynamicValue) _refs[at] = (int)reference;
            DbId text = _labels[at] = TextObjects.Create(_scene, 1);
            if (text.IsNull || TextSlots.SetFont(text, JournalName(caption, "AurString_Font")) < 0)
                throw new InvalidDataException("Missing CX character creation caption font.");
            TextSlots.AttachToPart(text, owner, JournalAnchor(owner, "text"), 1);
            TextSlots.SetTextWrapping(text, false);
            TextSlots.SetAlignment(text, JournalNumber(caption, "AurString_AlignH"));
            TextSlots.SetAlignmentVertical(text, JournalNumber(caption, "AurString_AlignV"));
            TextSlots.SetColorDefault(text, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
                JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
            DbAnim.ComposeFor(text);
        }

        private static string ReadNumber(DbId label) =>
            System.Text.Encoding.ASCII.GetString(EditSelect.Joined(TextObjects.Of(label)!));

        private object AttributeStats()
        {
            string Number(int slot) => ReadNumber(_labels[slot]);
            return new
            {
                help = DescriptionReceipt(),
                points = Number(AttributePoints), cost = _levelUp ? null : Number(AttributeCost),
                values = Enumerable.Range(AttributeValue, AttributeCount).Select(Number).ToArray()
            };
        }
    }
}
