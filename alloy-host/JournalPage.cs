using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalLabelRef(int generation, int view, int index, int* reference)
    {
        try
        {
            if (reference == null) throw new ArgumentNullException(nameof(reference));
            *reference = JournalArea(generation, view).JournalSortRef(index);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int JournalLabel(int generation, int view, int index, byte* text)
    {
        try { JournalArea(generation, view).SetJournalLabel(index, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private DbId _journalBody;
    // Slots 7..10 are the extra Messages control and the three quest sort radios.
    private readonly DbId[] _journalPageButtons = new DbId[4], _journalPageLabels = new DbId[4];
    private readonly int[] _journalRefs = [-1, -1, -1, -1];
    private int _journalPanelHeight;
    private int JournalButtonCount => _journalPage is 0 or 1 ? 4 : 1;
    private static readonly string[] JournalRadios = ["DateRadio", "NameRadio", "PriorityRadio"];

    private GffStruct JournalGui(string resource) => JournalGui(_resources, resource);

    private static GffStruct JournalGui(SessionCatalog catalog, string resource)
    {
        byte[] data = catalog.Read(resource, 2047) ?? throw new InvalidDataException($"Missing {resource}.gui.");
        return Gff.TryParse(data, out string? why) is { FileType: "GUI " } gui ? gui.Top :
            throw new InvalidDataException($"Invalid {resource}.gui: {why}");
    }

    private static Dictionary<string, GffStruct> JournalChildren(GffStruct obj)
    {
        if (obj.Get("Obj_ChildList") is not { Type: Gff.FieldType.List } children)
            throw new InvalidDataException("Missing journal control list.");
        return children.List.ToDictionary(child => JournalName(child, "Obj_Tag"), StringComparer.OrdinalIgnoreCase);
    }

    private static int JournalAnchor(DbId parent, string hook)
    {
        int anchor = DbAnim.PartByName(parent, hook);
        if (anchor < 0 || SceneDb.PartObj[anchor] != parent)
            throw new InvalidDataException($"Missing journal control anchor {hook}.");
        return anchor;
    }

    private void JournalRadio(int i, string parent, GffStruct radio)
    {
        string model = JournalName(radio, "Obj_ResRef");
        if (radio.Get("Obj_Type")?.Integer != 1 || !model.Equals("ctl_btn_xch", StringComparison.OrdinalIgnoreCase) ||
            !JournalName(radio, "Obj_Parent").Equals(parent, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"Invalid journal radio {i}.");
        DbId button = _journalPageButtons[i] = PartyControl(model, _journalScene);
        int anchor = JournalAnchor(_journalBody, JournalName(radio, "Obj_Parent_Hook"));
        ObjectSlots.AttachAt(button, Facade.ObjectShell(button), _journalBody, anchor, SceneDb.AttachTranslate);
        if (TextSlots.SetPositionOffset(button, new(JournalNumber(radio, "Obj_X"), JournalNumber(radio, "Obj_Y"),
                JournalNumber(radio, "Obj_Z"))) == 0)
            throw new InvalidOperationException($"CX refused journal radio {i} placement.");
        DbAnim.ComposeFor(button);
        SetScrollClip(button, "uncheckedup");

        var children = JournalChildren(radio);
        if (children.Count != 1) throw new InvalidDataException($"Expected one journal radio caption for {i}.");
        GffStruct child = children.Values.Single();
        if (child.Get("Obj_Type")?.Integer != 5 || child.Get("Obj_Caption")?.Struct is not { } caption ||
            !JournalName(child, "Obj_Parent").Equals(JournalName(radio, "Obj_Tag"), StringComparison.OrdinalIgnoreCase) ||
            caption.Get("Obj_StrRef")?.Integer is not long reference || reference is < 0 or > int.MaxValue)
            throw new InvalidDataException($"Invalid journal radio caption for {i}.");
        _journalRefs[i] = (int)reference;
        DbId label = _journalPageLabels[i] = TextObjects.Create(_journalScene, 1);
        float width = JournalNumber(child, "Obj_Label_Width"), height = JournalNumber(child, "Obj_Label_Height");
        if (label.IsNull || width <= 0 || height <= 0 || TextSlots.SetFont(label, JournalName(caption, "AurString_Font")) < 0)
            throw new InvalidDataException($"Cannot create journal radio caption {i}.");
        TextSlots.AttachToPart(label, button, JournalAnchor(button, JournalName(child, "Obj_Parent_Hook")), 1);
        if (TextSlots.SetPositionOffset(label, new(JournalNumber(child, "Obj_Label_X"), JournalNumber(child, "Obj_Label_Y"),
                JournalNumber(child, "Obj_Label_Z"))) == 0)
            throw new InvalidOperationException($"CX refused journal radio {i} caption placement.");
        TextSlots.SetMaxWidth(label, width);
        TextSlots.SetMaxHeight(label, height);
        TextSlots.SetTextWrapping(label, false);
        TextSlots.SetAlignment(label, JournalNumber(caption, "AurString_AlignH"));
        TextSlots.SetAlignmentVertical(label, JournalNumber(caption, "AurString_AlignV"));
        TextSlots.SetColorDefault(label, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
            JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
        DbAnim.ComposeFor(label);
    }

    private void OpenJournalPage()
    {
        if (!_journalBody.IsNull || !_journalPageButtons[0].IsNull)
            throw new InvalidOperationException("Retire the previous journal page first.");
        var pages = PanelHook(_journalPanel, "pages");
        float bottom;
        if (_journalPage == 2)
        {
            bottom = OpenJournalNotePage(pages);
        }
        else
        {
            var root = JournalGui("jnl_page_quest");
            string model = JournalName(root, "Obj_ResRef");
            if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_jnl_page1", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid journal quest page.");
            _journalBody = PartyControl(model, _journalScene, _journalPanel, "pages");
            if (_journalPage is 0 or 1)
            {
                var controls = JournalChildren(root);
                for (int i = 0; i < JournalRadios.Length; i++)
                {
                    if (!controls.TryGetValue(JournalRadios[i], out var radio))
                        throw new InvalidDataException($"Missing journal {JournalRadios[i]}.");
                    JournalRadio(i + 1, JournalName(root, "Obj_Tag"), radio);
                }
            }
            HitFeed.Fold();
            bottom = SceneDb.HitObjBMin[_journalBody.Index].Y;
        }
        const float unit = TextObjects.UnitPerPixel;
        _journalPanelHeight = checked((int)MathF.Round(-bottom / unit - _journalExtent.Y));
        if (_journalPanelHeight <= _journalExtent.W) throw new InvalidDataException("Invalid journal page depth.");

        // NWNAnalog's received Messages entry lives four design pixels below
        // the authored page. CX positions its model and measures its caption.
        DbId button = _journalPageButtons[0] = PartyControl("ctl_btn_pre_116", _journalScene);
        SetScrollClip(button, "up");
        HitFeed.Fold();
        Vector3 lo = SceneDb.HitObjBMin[button.Index], hi = SceneDb.HitObjBMax[button.Index];
        if (!(hi.X > lo.X && hi.Y > lo.Y)) throw new InvalidDataException("Empty journal Messages button.");
        var offset = new Vector3(_journalExtent.X * unit - pages.X - lo.X, bottom - 4 * unit - pages.Y - hi.Y, 0);
        ObjectSlots.AttachAt(button, Facade.ObjectShell(button), _journalPanel,
            JournalAnchor(_journalPanel, "pages"), SceneDb.AttachTranslate);
        if (TextSlots.SetPositionOffset(button, offset) == 0)
            throw new InvalidOperationException("CX refused the journal Messages position.");
        DbAnim.ComposeFor(button);
        DbId label = _journalPageLabels[0] = TextObjects.Create(_journalScene, 1);
        if (label.IsNull || TextSlots.SetFont(label, "fnt_galahad14") < 0 ||
            TextSlots.AttachCornersToObjects(label, button, "text0", "text1") == 0 ||
            TextObjects.Of(label) is not { MaxWidth: > 0, MaxHeight: > 0 })
            throw new InvalidDataException("Missing journal Messages caption corners or font.");
        TextSlots.SetTextWrapping(label, false);
        TextSlots.SetAlignment(label, .5f);
        TextSlots.SetAlignmentVertical(label, .5f);
        TextSlots.SetColorDefault(label, 1, 1, 1, 1);
        DbAnim.ComposeFor(label);
        HitFeed.Fold();
        _journalExtent.W = MathF.Round(-SceneDb.HitObjBMin[button.Index].Y / unit - _journalExtent.Y);
        if (!float.IsFinite(_journalExtent.W) || _journalExtent.W <= _journalPanelHeight)
            throw new InvalidDataException("Invalid journal Messages bounds.");
    }

    private void RequireJournalPage()
    {
        bool Attached(DbId obj, DbId parent) => SceneDb.Objects.Valid(obj) && SceneDb.ObjScene[obj.Index] == _journalScene &&
            SceneDb.ObjAttachTo[obj.Index] == parent;
        if (_journalPage == 2 ? !_journalBody.IsNull : !Attached(_journalBody, _journalPanel))
            throw new InvalidOperationException("Stale journal body.");
        if (_journalPage == 2) RequireJournalNotePage();
        for (int i = 0; i < JournalButtonCount; i++)
            if (!Attached(_journalPageButtons[i], i == 0 ? _journalPanel : _journalBody) ||
                !Attached(_journalPageLabels[i], _journalPageButtons[i]))
                throw new InvalidOperationException($"Stale journal page control {7 + i}.");
    }

    internal int JournalSortRef(int index)
    {
        RequireJournalPage();
        if (index is < 8 or > 10 || JournalButtonCount == 1)
            throw new ArgumentOutOfRangeException(nameof(index));
        return _journalRefs[index - 7];
    }

    internal void SetJournalLabel(int index, string text)
    {
        RequireJournalPage();
        if (index < 7 || index >= 7 + JournalButtonCount || string.IsNullOrWhiteSpace(text))
            throw new InvalidDataException($"Invalid journal page caption {index}.");
        var label = _journalPageLabels[index - 7];
        var payload = PanelTextBytes(text);
        TextSlots.SetText(label, payload);
        var doc = TextObjects.Of(label)!;
        if (!EditSelect.Joined(doc).SequenceEqual(payload))
            throw new InvalidDataException($"Incomplete CX journal label {index}.");
        TextSlots.RefreshDisplay(label);
        // Some radio boxes were sized for a narrower font. Let CX measure a
        // clipped caption and use only the free space up to the next control.
        if (index > 7 && doc.AlignH == 0 && doc.LineCount == 1 && doc.Lines[0].VisibleLength < payload.Length)
        {
            int next = index - 7 + 1;
            float right = next < JournalButtonCount
                ? SceneDb.HitObjBMin[_journalPageButtons[next].Index].X
                : (_journalExtent.X + _journalExtent.Z) * TextObjects.UnitPerPixel;
            float available = right - SceneDb.ObjPos[label.Index].X;
            float authored = doc.MaxWidth;
            if (available > authored)
            {
                TextSlots.SetMaxWidth(label, 0);
                TextSlots.RefreshDisplay(label);
                float measured = TextSlots.GetLinePixelWidth(label, 0) * TextObjects.UnitPerPixel;
                TextSlots.SetMaxWidth(label, Math.Clamp(measured, authored, available));
                TextSlots.RefreshDisplay(label);
            }
        }
        DbAnim.ComposeFor(label);
    }

    private void PlaceJournalPage(int pressed, int hover, int sort)
    {
        RequireJournalPage();
        if (_journalPage == 2 && _journalNoteEditor == null)
            throw new InvalidOperationException("Missing personal journal notes.");
        if (JournalButtonCount == 1 ? sort != -1 : (uint)sort > 2)
            throw new InvalidDataException("Invalid journal sorting mode.");
        for (int i = 0; i < JournalButtonCount; i++)
        {
            if (TextObjects.Of(_journalPageLabels[i]) is not { LineCount: > 0 })
                throw new InvalidOperationException($"Missing journal page caption {i + 7}.");
            bool down = pressed == 7 + i, over = hover == 7 + i;
            string clip = i == 0 ? (down ? "down" : over ? "hilite" : "up") :
                i == sort + 1 ? (down ? "checkeddown" : over ? "checkedhilite" : "checkedup") :
                (down ? "uncheckeddown" : over ? "hilite" : "uncheckedup");
            SetScrollClip(_journalPageButtons[i], clip);
        }
    }

    private Vector4 JournalPageBounds(int slot)
    {
        RequireJournalPage();
        if (slot == 12) return new(0, 0, _journalExtent.Z, _journalPanelHeight);
        Vector3 lo, hi;
        if (slot == 16 && !_journalBody.IsNull)
        {
            Vector3 a = PanelHook(_journalBody, "view0"), b = PanelHook(_journalBody, "view1");
            lo = Vector3.Min(a, b);
            hi = Vector3.Max(a, b);
        }
        else
        {
            if (slot < 7 || slot >= 7 + JournalButtonCount) throw new ArgumentOutOfRangeException(nameof(slot));
            HitFeed.Sync();
            int id = _journalPageButtons[slot - 7].Index;
            lo = SceneDb.HitObjBMin[id];
            hi = SceneDb.HitObjBMax[id];
        }
        var rect = new Vector4(lo.X, -hi.Y, hi.X - lo.X, hi.Y - lo.Y) / TextObjects.UnitPerPixel;
        rect.X -= _journalExtent.X;
        rect.Y -= _journalExtent.Y;
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Empty CX journal page bounds {slot}.");
        return rect;
    }

    private int PickJournalPage(DbId hit)
    {
        if (!hit.IsNull)
            for (int i = 0; i < JournalButtonCount; i++)
                if (hit == _journalPageButtons[i] || hit == _journalPageLabels[i]) return i + 7;
        return -1;
    }

    private int JournalRecipe(DbId model)
    {
        if (!_journalPlaced || _journalPresents == 0 || !SceneDb.Objects.Valid(model)) return -1;
        int first = SceneDb.ObjPartFirst[model.Index];
        for (int part = first; part < first + SceneDb.ObjPartCount[model.Index]; part++)
        {
            int recipe = SceneDb.PartRecipe[part];
            if (recipe < 0 || !SceneDb.PartEnabled[part] || SceneDb.PartMerged[part]) continue;
            var tex = SceneDb.PartTex(part, recipe, 0);
            if (!tex.IsNull && TexRegistry.StateOf(tex) == TexState.Resident) return recipe;
        }
        return -1;
    }

    private object? JournalPageStats
    {
        get
        {
            if (_journalPageButtons[0].IsNull) return null;
            object Control(int i)
            {
                DbId button = _journalPageButtons[i], label = _journalPageLabels[i];
                var doc = TextObjects.Of(label)!;
                return new
                {
                    index = i + 7, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                    model = SceneDb.ObjModel[button.Index]?.Name, recipe = JournalRecipe(button),
                    clip = DbAnim.CurrentAnimation(button), text = label.Value, caption = CompassCaption(doc),
                    vertices = doc.QuadVerts, labelRef = _journalRefs[i]
                };
            }
            int sort = -1;
            for (int i = 1; i < JournalButtonCount; i++)
                if (DbAnim.CurrentAnimation(_journalPageButtons[i]) is "checkedup" or "checkedhilite" or "checkeddown")
                    sort = i - 1;
            return new
            {
                panel = _journalBody.Value, parent = _journalBody.IsNull ? 0u : SceneDb.ObjAttachTo[_journalBody.Index].Value,
                model = _journalBody.IsNull ? "" : SceneDb.ObjModel[_journalBody.Index]?.Name, recipe = JournalRecipe(_journalBody),
                sort, messages = Control(0), buttons = Enumerable.Range(1, JournalButtonCount - 1).Select(Control).ToArray()
            };
        }
    }

    private void ReleaseJournalPage()
    {
        for (int i = _journalPageButtons.Length - 1; i >= 0; i--)
        {
            if (SceneDb.Objects.Valid(_journalPageLabels[i])) TextObjects.Destroy(_journalPageLabels[i]);
            if (SceneDb.Objects.Valid(_journalPageButtons[i])) DestroyModelObject(_journalPageButtons[i]);
            _journalPageButtons[i] = _journalPageLabels[i] = default;
            _journalRefs[i] = -1;
        }
        if (SceneDb.Objects.Valid(_journalBody)) DestroyModelObject(_journalBody);
        _journalBody = default;
        _journalPanelHeight = 0;
    }
}
