using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // A browser dialog owns its own scene and camera, including when an OK
    // notice covers an existing player-name dialog. The browser owns the lease.
    internal sealed partial class BrowserPanel : IDisposable
    {
        private const int Direct = 2, Profile = 3, Notice = 4, PlayerPassword = 5, Filters = 7, Connect = 12, Confirm = 14, Subrace = 18;
        private const int MessageBox = 3;
        private const int PasswordLimit = 255, ModuleLimit = 1024;
        private const int NotFull = 5, NotFullLabel = 7, ModuleLabel = 10;
        private const int FirstEdit = 3, Password = 4, Check = 4, Reason = 7, Panel = 8, CheckLabel = 9, Profiles = 10;
        private static readonly string[] DirectTags =
        [
            "OkButton", "CancelButton", "XButton", "IPEditBox", "PasswordEditBox",
            "TGuiLabel", "PasswordLabel", "TGuiLabel2"
        ];
        private static readonly string[] ProfileTags =
        [
            "OkButton", "CancelButton", "XButton", "PNameEditBox", "PasswordCheck",
            "TGuiLabel1", "TGuiLabel", "TGuiReason"
        ];
        private static readonly string[] FilterTags =
        [
            "OkButton", "CancelButton", "XButton", "ModuleEdit", "HavePeopleBox", "NotFullBox", "TGuiLabel2"
        ];
        private static readonly string[] NoticeTags = ["OkButton", "MessageLabel"];
        private static readonly string?[] PasswordTags = ["OkButton", "CancelButton", null, null, "PasswordEditBox", "TGuiLabel"];
        private static readonly string?[] ConnectTags = [null, "CancelButton", null, "MessageBox"];

        private readonly SessionCatalog _catalog;
        private readonly bool _levelUp;
        private readonly DbId[] _controls, _labels;
        private readonly int[] _refs;
        private readonly PanelEditor?[] _editors;
        private DbId _scene, _camera, _panel;
        private Vector4 _extent;
        private int _maskFont = -1, _focus = -1, _presents, _issued;
        private bool _placed, _requested, _disposed, _pending, _checked;
        private bool? _blankOnOpen;

        internal int View { get; }
        internal int Role { get; }
        private const int LevelSummary = 36;
        private static readonly string?[] SummaryTags =
            ["OkButton", "CancelButton", null, null, "Title", null, "EditBox"];
        internal static bool IsLevelRole(int role) => role is ClassChoice or Attributes or Skills or Feats or Spells or Domains or School or Associate or LevelSummary;
        internal bool CanOpenLevelNotice(int role) => _levelUp &&
            (Role, role) is (Feats, FeatInfo or FeatGroup) or (Spells, FeatInfo) or (Associate, OkScroll);
        private bool PendingCancel => _levelUp && Role is Skills or Feats or Spells;

        internal BrowserPanel(SessionCatalog catalog, int view, int role, bool levelUp = false)
        {
            ArgumentNullException.ThrowIfNull(catalog);
            if (levelUp ? !IsLevelRole(role) : role == LevelSummary) throw new ArgumentOutOfRangeException(nameof(role));
            _levelUp = levelUp;
            if (role is not (Direct or Profile or Notice or PlayerPassword or Details or Filters or Internet or History or Favorites or Login or Connect or Chooser or Confirm or Creation or Gender or Race or Subrace or Portrait or ClassChoice or Alignment or Attributes or PackageChoice or Skills or Feats or FeatInfo or FeatGroup or Spells or Domains or School or Associate or OkScroll or Appearance or Information or LevelSummary)) throw new ArgumentOutOfRangeException(nameof(role));
            if (view < 0 || !GuiPass.Capturing || !ReferenceEquals(TexRegistry.SessionSource, catalog))
                throw new InvalidOperationException("Missing CX browser view, GUI pass or catalog.");
            Role = role;
            View = view;
            _catalog = catalog;
            _editors = new PanelEditor?[IsInformation ? 4 : role == Login ? 3 : 2];
            _feats = UsesFeatRows ? [new(0), new(1)] : [];
            int count = IsInformation ? InformationVoiceLabel + 1 : IsAppearance ? AppearanceBoard : IsSpells ? SpellCannotLearn + 1 : UsesFeatRows ? FeatTags.Length : IsSkillChoice ? SkillTags.Length : IsAttributes ? AttributeValue + AttributeCount : HasRadioChoices ? LastRadio + 1 : IsPortrait ? PortraitGrid + 1 : role == Subrace ? EditPopupTags.Length : HasChoiceList ? ChoiceList + 1 : IsGender ? CreationHelp + 1 : IsCreation ? CreationStatus + 1 : IsChooser ? ChooserNotice + 1 : role == Login ? Status + 1 : IsList ? 36 : role == Details ? LastCaption + 1 : Profiles + 1;
            _controls = new DbId[count];
            _labels = new DbId[count];
            _refs = new int[count];
            Array.Fill(_refs, -1);
            try { Create(); RequireActive(); }
            catch { Dispose(); throw; }
        }

        private bool HasPassword => Role is Direct or PlayerPassword or Login;

        private bool IsStatusMessage(int slot) => Role == Connect && slot == MessageBox;

        private bool IsEdit(int slot) =>
            slot == FirstEdit && Role is (Direct or Profile or Filters or Login or Subrace or Associate) || slot == Password && HasPassword ||
            Role == Login && slot == LoginPlayer || IsInformation && slot is >= FirstEdit and <= Biography;

        private bool IsCheck(int slot) =>
            Role == Profile && slot == Check || Role == Filters && slot is (Check or NotFull);

        private bool IsButton(int slot) => IsList ? slot is >= 0 and < Status && !_controls[slot].IsNull :
            IsChooser ? slot is >= 0 and <= 5 or >= 9 and <= 11 :
            IsCreation ? slot is >= 0 and < CreationTitle :
            IsInformation ? slot is 0 or 1 or 2 or 7 :
            IsAppearance ? slot is 0 or 1 or >= AppearanceArrow and < AppearanceBoard :
            Role == Connect ? slot == 1 :
            IsAttributes ? slot is >= 0 and < 3 or >= AttributeDown and < AttributeCost :
            HasRadioChoices ? slot is >= 0 and < 3 or >= FirstRadio and <= LastRadio :
            IsSpells ? slot is >= 0 and < 4 || SpellLevelButton(slot) :
            IsScrollPopup ? slot == 0 || Role is (FeatGroup or LevelSummary) && slot == 1 :
            IsClassChoice || IsSkillChoice || IsDomains || IsAssociate ? slot is >= 0 and < 3 :
            Role is Details or Gender or Race or PackageChoice or Feats ? slot is >= 0 and < 4 :
            Role == Login ? slot is 0 or 1 or 2 or 6 or 7 or 9 :
            slot == 0 || slot == 1 && Role != Notice ||
            slot == 2 && Role is (Direct or Profile or Filters) || IsCheck(slot) || Role == Profile && slot == Profiles;

        private bool HasSlot(int slot) => (uint)slot < _controls.Length &&
            (!_controls[slot].IsNull || !_labels[slot].IsNull);

        private void Create()
        {
            if (IsChooser) { CreateChooser(); return; }
            if (IsCreation) { CreateCreation(); return; }
            if (IsAppearance) { CreateAppearance(); return; }
            if (Role == Login) { CreateLogin(); return; }
            if (Role == Details) { CreateDetails(); return; }
            if (IsList) { CreateList(); return; }
            (string resource, string?[] tags) = Role switch
            {
                Connect => ("server_connect", ConnectTags),
                Gender => ("cg_sex", GenderTags),
                Race => ("cg_race", RaceTags),
                ClassChoice => ("cg_class", ClassTags),
                PackageChoice => ("cg_package", PackageTags),
                Skills => ("cg_skills", SkillTags),
                Feats => ("cg_feats", FeatTags),
                Spells => ("cg_spells", SpellTags),
                Domains => ("cg_domain", DomainTags),
                FeatInfo => ("cg_spellinfo", FeatInfoTags),
                FeatGroup => ("cg_feats_popup", FeatGroupTags),
                Alignment => ("cg_alignment", AlignmentTags),
                School => ("cg_school", SchoolTags),
                Associate => ("cg_familiar", AssociateTags),
                Information => ("cg_char_info", InformationTags),
                OkScroll => ("okscrollpanel", OkScrollTags),
                LevelSummary => ("cg_lvlup_summary", SummaryTags),
                Attributes => (_levelUp ? "cg_levup_attrib" : "cg_attributes", AttributeTags),
                Portrait => ("cg_portrait", PortraitTags),
                Filters => ("serverlist_filt", FilterTags),
                Profile => ("multi_login", ProfileTags),
                Notice => ("okpanel", NoticeTags),
                Confirm => ("okcancelpanel", ExitTags),
                Subrace => ("util_editpopup", EditPopupTags),
                PlayerPassword => ("playerpassword", PasswordTags),
                _ => ("directconnect", DirectTags)
            };
            GffStruct root = JournalGui(_catalog, resource);
            string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
            string expected = Role switch
            {
                Connect => "pnl_connectstat",
                LevelSummary => "pnl_lvlup_sum",
                Gender or Race or ClassChoice or PackageChoice or Skills or Feats or Spells or Domains or Alignment or School or Associate or Attributes or Information => "pnl_chr_genm",
                Portrait => "pnl_chr_portrait",
                FeatInfo or FeatGroup => "pnl_cg_spinfo",
                Filters => "pnl_opt_gen",
                Profile => "pnl_vidopts",
                PlayerPassword => "pnl_util_ok_save",
                _ => "pnl_util_ok"
            };
            if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals(expected, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Invalid {resource} panel.");
            var children = JournalChildren(root);
            (_scene, _camera) = MapScene(model.ToUpperInvariant());
            _panel = PartyControl(model, _scene);
            for (int slot = 0; slot < tags.Length; ++slot)
            {
                if (tags[slot] is not { } tag || IsAttributes && _levelUp && slot == AttributeCostLabel) continue;
                int type = IsPortrait && slot == PortraitPreview || IsAttributes && slot == AttributeGroup ? 3 :
                    IsAttributes && slot is >= AttributeName and < AttributeDown ? 9 :
                    IsEdit(slot) || IsStatusMessage(slot) || IsInformation && slot == InformationVoices || HasDescription && slot == DescriptionSlot ||
                    HasChoiceList && slot == ChoiceList || UsesFeatRows && slot is FeatAvailable or FeatKnown ? 8 : IsCheck(slot) ? 2 :
                    slot == 2 && Role is not (Confirm or Subrace or Portrait or Feats or Spells or Associate or Information) && !HasCreationHelp ? 1 : IsButton(slot) ? 9 : 5;
                // CG_RACE names the actual panel model as SubRaceButton's parent.
                string ownerTag = IsRace && slot == 3 ? model : parent;
                if (!children.TryGetValue(tag, out var source) ||
                    source.Get("Obj_Type")?.Integer != type ||
                    !ownerTag.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid {resource} control {tag}.");
                DbId owner = _panel;
                if (type != 5)
                {
                    owner = AttachBrowserControl(slot, source, _panel);
                    if (IsPortrait && slot == PortraitPreview) { CreatePortraitGrid(); continue; }
                    if (IsAttributes && slot is AttributeGroup or >= AttributeName and < AttributeDown)
                    {
                        CreateAttributeGroup(slot, source, owner);
                        continue;
                    }
                    if (IsInformation && type == 8)
                    {
                        CreateInformationFields(slot, source);
                        if (slot == InformationVoices) continue;
                    }
                    if (HasCreationHelp && slot == CreationHelp) { CreateCreationHelp(source); continue; }
                    if (IsScrollPopup && slot == CreationHelp) { CreatePopupDocument(source); continue; }
                    if (HasChoiceList && slot == ChoiceList) { CreateChoiceList(source); continue; }
                    if (UsesFeatRows && type == 8) { CreateFeatList(slot, source); continue; }
                    if (type != 8 || IsStatusMessage(slot)) SetScrollClip(owner, type == 2 ? "uncheckedup" : "up");
                    if (type == 1) continue;
                    if (type == 2 || Role == Filters && type == 8)
                    {
                        (string child, int label) = slot switch
                        {
                            Check when Role == Profile => ("TGuiLabel3", CheckLabel),
                            Check => ("TGuiLabel321", CheckLabel),
                            NotFull => ("TGuiLabel32", NotFullLabel),
                            FirstEdit => ("TGuiLabel1", ModuleLabel),
                            _ => throw new InvalidDataException($"Unexpected browser label owner {slot}.")
                        };
                        if (!JournalChildren(source).TryGetValue(child, out var nested) ||
                            nested.Get("Obj_Type")?.Integer != 5 ||
                            !tag.Equals(JournalName(nested, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                            throw new InvalidDataException($"Missing browser caption {child}.");
                        CreateText(label, nested, owner);
                        if (type == 2) continue;
                    }
                }
                // CG_SCHOOL's wide General button has a single centered text anchor.
                if (Role == School && slot == FirstRadio) AnchorCaption(slot, source, owner);
                else CreateText(slot, source, owner);
            }

            HitFeed.Fold();
            Vector3 lo = SceneDb.HitObjBMin[_panel.Index], hi = SceneDb.HitObjBMax[_panel.Index];
            for (int slot = 0; slot < _controls.Length; ++slot)
            {
                // editsvrstat has text anchors only, with no mesh of its own.
                DbId control = _controls[slot];
                if (control.IsNull || IsStatusMessage(slot) || IsSpells && slot >= SpellEmpty) continue;
                lo = Vector3.Min(lo, SceneDb.HitObjBMin[control.Index]);
                hi = Vector3.Max(hi, SceneDb.HitObjBMax[control.Index]);
            }
            _extent = SheetBox(lo, hi);
            _extent.Z = MathF.Ceiling(_extent.Z);
            _extent.W = MathF.Ceiling(_extent.W);
            if (Role == Profile) AddProfilesButton(children["OkButton"]);
        }

        private DbId AttachBrowserControl(int slot, GffStruct source, DbId parent)
        {
            DbId control = _controls[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _scene);
            int part = JournalAnchor(parent, JournalName(source, "Obj_Parent_Hook"));
            ObjectSlots.AttachAt(control, Facade.ObjectShell(control), parent, part, SceneDb.AttachTranslate);
            PvpOffset(control, source, "Obj_");
            return control;
        }

        private void CreateText(int slot, GffStruct source, DbId owner)
        {
            bool edit = IsEdit(slot), message = Role == Notice && slot == 1 || Role is (Confirm or Subrace) && slot == 2 || IsStatusMessage(slot);
            bool description = HasDescription && slot == DescriptionSlot;
            bool field = Role == Details && slot is >= 4 and <= Description || IsSkillChoice && slot is SkillPoints or SkillCost ||
                UsesFeatRows && slot == FeatRemaining || Role == FeatInfo && slot == FeatPopupTitle || IsScrollPopup && description;
            if (source.Get("Obj_Caption")?.Struct is not { } caption)
                throw new InvalidDataException($"Missing browser caption {slot}.");
            if (Role is not (Login or Confirm) && !field && !edit && !message && !(Role == Profile && slot is (Reason or Profiles)))
            {
                if (caption.Get("Obj_StrRef")?.Integer is not long strref || strref is < 0 or > int.MaxValue)
                    throw new InvalidDataException($"Invalid browser string reference {slot}.");
                // CG_CLASS binds the creation-mode title at startup (0x1408ec4b0).
                _refs[slot] = IsClassChoice && !_levelUp && slot == 4 ? 61920 : (int)strref;
            }
            // Single-line input still needs a wrapped document to keep long
            // values intact and scroll to the caret. Enter is a browser command.
            bool wrap = edit || message || description && Role != FeatGroup;
            DbId text = _labels[slot] = TextObjects.Create(description ? _descriptionScene : _scene, wrap || description ? -1 : 1);
            ConfigureDialogText(text, source, caption, owner, source.Get("Obj_Type")?.Integer == 5, wrap);
            if (HasPassword && slot == Password)
            {
                _maskFont = TextSlots.SetFontPassword(text, JournalName(caption, "AurString_Font"), (byte)'*');
                if (_maskFont < 0) throw new InvalidDataException("CX refused the masked editor font.");
            }
        }

        private void AddProfilesButton(GffStruct ok)
        {
            // NWNAnalog's additional Login profiles action uses the installed
            // button and the OK control's parent hook, depth and caption style.
            DbId button = _controls[Profiles] = PartyControl("ctl_btn_pre_176", _scene);
            SetScrollClip(button, "up");
            int part = JournalAnchor(_panel, JournalName(ok, "Obj_Parent_Hook"));
            ObjectSlots.AttachAt(button, Facade.ObjectShell(button), _panel, part, SceneDb.AttachTranslate);
            DbAnim.ComposeFor(button);
            HitFeed.Fold();
            Vector4 box = SheetBox(SceneDb.HitObjBMin[button.Index], SceneDb.HitObjBMax[button.Index]);
            const float unit = TextObjects.UnitPerPixel;
            var offset = new Vector3((_extent.X + (_extent.Z - box.Z) / 2 - box.X) * unit,
                (box.Y - _extent.Y - 75) * unit, JournalNumber(ok, "Obj_Z"));
            if (TextSlots.SetPositionOffset(button, offset) == 0)
                throw new InvalidOperationException("CX refused the Login profiles button placement.");
            DbAnim.ComposeFor(button);
            CreateText(Profiles, ok, button);
        }

        private bool Masked => _maskFont >= 0 && TextSlots.GetCurrentFontIndex(_labels[Password]) == _maskFont;

        private void RequireActive()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (!ReferenceEquals(TexRegistry.SessionSource, _catalog) || !GuiPass.Capturing ||
                !SceneDb.Scenes.Valid(_scene) || !SceneDb.Cameras.Valid(_camera) || SceneDb.CamScene[_camera.Index] != _scene ||
                !SceneDb.Objects.Valid(_panel) || SceneDb.ObjScene[_panel.Index] != _scene || HasPassword && !Masked)
                throw new InvalidOperationException("Stale or unmasked CX browser panel.");
            if (Role == Details) { RequireDetailsAttachments(); return; }
            if (IsAppearance) RequireAppearanceBoard();
            if (HasChoiceList || IsInformation) RequireChoiceList();
            if (UsesFeatRows) { RequireFeatList(0, false); RequireFeatList(1, false); }
            if (IsPortrait) RequirePortraitGrid();
            if (HasDescription && (!SceneDb.Scenes.Valid(_descriptionScene) || !SceneDb.Cameras.Valid(_descriptionCamera) ||
                SceneDb.CamScene[_descriptionCamera.Index] != _descriptionScene))
                throw new InvalidOperationException("Stale character creation help view.");
            if (IsChooser) { RequireChooser(); return; }
            if (IsList) { RequireList(); return; }
            for (int slot = 0; slot < _controls.Length; ++slot)
            {
                DbId control = _controls[slot], text = _labels[slot];
                if (!control.IsNull && (!SceneDb.Objects.Valid(control) ||
                    SceneDb.ObjScene[control.Index] != _scene ||
                    SceneDb.ObjAttachTo[control.Index] != (IsInformation && slot is >= FirstEdit and < Biography ? _controls[Biography] :
                        IsAppearance ? AppearanceParent(slot) : IsAttributes ? AttributeParent(slot) : IsSpells ? SpellParent(slot) : _panel)))
                    throw new InvalidOperationException($"Detached browser control {slot}.");
                if (text.IsNull) continue;
                DbId parent = slot switch
                {
                    > InformationTitle when IsInformation => InformationCaptionParent(slot),
                    CheckLabel when IsCheck(Check) => _controls[Check],
                    NotFullLabel when Role == Filters => _controls[NotFull],
                    ModuleLabel when Role == Filters => _controls[FirstEdit],
                    CreationStatus when IsAppearance => _controls[AppearanceFrame],
                    CreationHelpTitle when HasCreationHelp => DescriptionBox,
                    SkillHeader when IsSkillChoice => ChooserListBox,
                    >= FeatHeader when Role == Feats => _feats[slot - FeatHeader].Box,
                    >= AttributeValue when IsAttributes => AttributeParent(slot),
                    _ => control.IsNull ? _panel : control
                };
                if (TextObjects.Of(text) == null || SceneDb.ObjScene[text.Index] != (HasDescription && slot == DescriptionSlot ? _descriptionScene : _scene) ||
                    SceneDb.ObjAttachTo[text.Index] != parent)
                    throw new InvalidOperationException($"Detached browser caption {slot}.");
            }
        }

        internal int Reference(int slot)
        {
            RequireActive();
            if (!HasSlot(slot)) throw new ArgumentOutOfRangeException(nameof(slot));
            return _refs[slot];
        }

        private static bool ValidEdit(string text) =>
            !text.AsSpan().ContainsAny('\r', '\n', '\0') && text.All(WindowInputs.HasGameByte);

        private bool ValidEditorInput(int slot, string text) =>
            IsInformation && slot == Biography ? !text.Contains('\0') && text.All(WindowInputs.HasGameByte) : ValidEdit(text);

        internal void Label(int slot, string text)
        {
            RequireActive();
            if ((IsAppearance || IsInformation) && _requested) throw new InvalidOperationException("Already submitted creation dialog.");
            if (IsPortrait && slot == PortraitPreview) { SetPortraitPreview(text); return; }
            if (IsSpells && SpellLevelButton(slot)) { BindSpellLevel(slot, text); return; }
            if (IsFeatPopup && slot is FeatPopupImage or FeatPopupTitle or CreationHelp) { SetFeatPopupLabel(slot, text); return; }
            if (IsSkillChoice && slot >= SkillRank)
            {
                if ((uint)(slot - SkillRank) >= _chooserRows.Count) throw new ArgumentOutOfRangeException(nameof(slot));
                SetSkillRank(_chooserRows[slot - SkillRank], text);
                return;
            }
            if (Role == Login && !IsEdit(slot))
            {
                if (slot >= LoginChoice) SetLoginDropItem(slot, text);
                else if (slot is Status or LoginHelp) SetStoreText(_labels[slot], WindowInputs.EncodeChat(text), true);
                else throw new ArgumentOutOfRangeException(nameof(slot));
                return;
            }
            if ((uint)slot >= _labels.Length || _labels[slot].IsNull)
                throw new ArgumentOutOfRangeException(nameof(slot));
            if (Role == Details) { DetailLabel(slot, text); return; }
            if (UsesFeatRows && slot == FeatRemaining)
            {
                if (_requested) throw new InvalidOperationException("Already submitted feat count.");
                if (text.Length == 0) SetDynamicField(_labels[slot], text, false);
                else SetFreeOptionsCaption(_labels[slot], text, null);
                return;
            }
            if (IsAppearance && slot == CreationStatus) { SetDynamicField(_labels[slot], text, true); return; }
            if (IsAttributes && AttributeNumber(slot) || IsSkillChoice && slot is SkillPoints or SkillCost)
            {
                if (_requested) throw new InvalidOperationException("Already submitted character creation values.");
                SetDynamicField(_labels[slot], text, false);
                return;
            }
            if (HasCreationHelp && slot is CreationHelpTitle or CreationHelp || Role is (OkScroll or LevelSummary) && slot == CreationHelp)
            { SetCreationHelp(slot, text); return; }
            if (HasRecord && !IsAssociate) { SetChooserLabel(slot, text); return; }
            if (IsList) { SetListLabel(slot, text); return; }
            DbId id = _labels[slot];
            if (!IsEdit(slot))
            {
                if (Role == Profile && slot == Reason && text.Length == 0)
                {
                    TextObjects.DeleteText(TextObjects.Of(id)!);
                    TextSlots.RefreshDisplay(id);
                    return;
                }
                if (string.IsNullOrWhiteSpace(text)) throw new InvalidDataException("Empty browser caption.");
                if (IsStatusMessage(slot))
                {
                    // The installed CGuiEditScroll is read-only. Keep the most
                    // recent status in view using CX's measured display block.
                    SetStoreText(id, text, true);
                    TextDoc status = TextObjects.Of(id)!;
                    if (status.VisibleLines <= 0) throw new InvalidOperationException("No visible CX connection status lines.");
                    if (status.TopLine + status.VisibleLines < status.LineCount)
                    {
                        TextSlots.ScrollToLine(id, status.LineCount - status.VisibleLines);
                        TextObjects.ShowAsManyLines(status);
                    }
                }
                else if (IsInformation ? slot > InformationTitle : slot is 5 or 6 or 7 or CheckLabel || IsAppearance && slot is >= AppearanceRow and < AppearancePanel ||
                         Role == Filters && slot == ModuleLabel ||
                         IsSkillChoice && slot >= SkillHeader || Role == Feats && slot >= FeatHeader ||
                         IsSpells && slot >= SpellEmpty)
                    SetFreeOptionsCaption(id, text, null);
                else SetStoreText(id, text, Role == Notice && slot == 1 || Role is (Confirm or Subrace) && slot == 2);
                return;
            }

            int index = slot - FirstEdit;
            var editor = _editors[index];
            if (HasPassword && Role != Login && (_placed || editor != null))
                throw new InvalidOperationException("Browser editor already initialized.");
            if (!ValidEditorInput(slot, text) || Role == Filters && text.Length > ModuleLimit ||
                Role == Login && text.Length > LoginLimit(slot) || IsAssociate && text.Length > AssociateNameLimit)
                throw new InvalidDataException("Invalid browser editor value.");
            if ((Role == PlayerPassword || Role == Login && slot == Password) && text.Length != 0)
                throw new InvalidDataException("Invalid browser editor seed.");
            var doc = TextObjects.Of(id)!;
            byte[] bytes = PanelTextBytes(text);
            try
            {
                // A normalized name or an updated profile replaces the actual
                // document, clearing any old selection with CX's focus owner.
                bool restore = editor?.Focused == true;
                if (restore) editor!.Focus(false);
                if (Role == Login || IsAssociate || IsInformation)
                {
                    ClearBrowserEdit(doc);
                    // Joined reuses a shared scratch span. Replace its previous
                    // edit with the longer public help text, including any tail.
                    if (Role == Login && slot == Password) _ = EditSelect.Joined(TextObjects.Of(_labels[LoginHelp])!);
                }
                TextSlots.SetText(id, bytes);
                if (!EditSelect.Joined(doc).SequenceEqual(bytes))
                    throw new InvalidDataException("Incomplete browser editor content.");
                if (Role == PlayerPassword || Role == Login && slot == Password)
                    _blankOnOpen ??= EditSelect.Total(doc) == 0;
                TextSlots.RefreshDisplay(id);
                TextObjects.ShowAsManyLines(doc);
                DbAnim.ComposeFor(id);
                _editors[index] ??= new PanelEditor(id);
                if (restore) editor!.Focus(true);
            }
            finally { Array.Clear(bytes); }
        }

        private static string CheckClip(bool selected, bool pressed, bool hover) => selected
            ? pressed ? "checkeddown" : hover ? "checkedhilite" : "checkedup"
            : pressed ? "uncheckeddown" : hover ? "hilite" : "uncheckedup";

        internal void Place(int x, int y, int pressed, int hover, int focus, int checks, bool pending, int? radio = null,
            int? skill = null, (int Available, int Known)? feats = null,
            (int Level, bool Empty, bool CannotLearn)? spells = null,
            (int First, int Second, int Available, int Chosen)? domains = null)
        {
            RequireActive();
            int allowed = Role switch { Filters or Gender or Portrait or FeatGroup or LevelSummary => 3, Profile or FeatInfo or OkScroll => 1, Associate => AssociateMask, Information => InformationMask, Race or PackageChoice or Feats => 15, Spells => SpellMask, ClassChoice or Skills or Domains => 7, Alignment or School => RadioButtons, Attributes => AttributeButtons, _ => 0 };
            bool Valid(int slot) => slot == -1 || IsButton(slot) || Role == Alignment && slot == 4 ||
                IsAttributes && AttributeHelpHit(slot) || IsSkillChoice && !SkillChild(slot).IsNull || UsesFeatRows && IsFeatSlot(slot) ||
                Role == FeatGroup && slot >= ChooserRowBase && slot - ChooserRowBase < _featGroupCount ||
                IsAssociate && AssociateSlot(slot) ||
                IsInformation && (IsEdit(slot) || InformationVoiceSlot(slot)) ||
                HasChoiceList && !IsSkillChoice && !IsAssociate && slot == 4 ||
                IsDomains && !DomainControl(slot).IsNull ||
                HasChoiceList && !IsDomains && slot >= ChooserRowBase && slot - ChooserRowBase < _chooserRows.Count ||
                IsPortrait && slot >= ChooserRowBase && slot - ChooserRowBase < _chooserRows.Count;
            if (HasRadioChoices != radio.HasValue || radio is < -1 or > 8 || Role == School && radio == -1 ||
                IsSkillChoice != skill.HasValue || skill is int index && (index < -1 || index >= _chooserCount) ||
                PendingCancel && pending && (checks & ~2) != 0 ||
                IsDomains != domains.HasValue || IsSpells != spells.HasValue || spells is { Level: < -1 or >= SpellLevels } ||
                UsesFeatRows != feats.HasValue || (HasCreationHelp || IsPortrait || UsesFeatRows || IsScrollPopup || IsAssociate || IsInformation) && _requested || IsGender && checks == 3 ||
                IsList || HasRecord && !IsAssociate || Role is Details or Login or Appearance || !Valid(pressed) || !Valid(hover) ||
                (IsAssociate || IsInformation) && (pending && checks != 0 || focus != -1 && (checks & (1 << focus)) == 0) ||
                focus != -1 && !IsEdit(focus) || (checks & ~allowed) != 0 || Role is not (Profile or Connect or PackageChoice or Skills or Feats or FeatInfo or FeatGroup or Spells or Associate or Information) && pending)
                throw new InvalidDataException("Invalid browser control state.");
            if (!_placed)
            {
                for (int slot = 0; slot < _labels.Length; ++slot)
                {
                    if (_labels[slot].IsNull || Role == Profile && slot == Reason) continue;
                    if (IsEdit(slot) ? _editors[slot - FirstEdit] == null :
                        TextObjects.Of(_labels[slot]) is not { LineCount: > 0 })
                        throw new InvalidOperationException($"Missing browser label {slot}.");
                }
            }
            if (IsScrollPopup) RequirePopupDocument();
            if (PositionPanel(x, y, 0) && HasDescription) PositionDescription(x, y);
            if (spells is { } spell) PlaceSpells(spell.Level, spell.Empty, spell.CannotLearn);
            if (feats is { } selectedFeats) PlaceFeatLists(x, y, pressed, hover, selectedFeats.Available, selectedFeats.Known, pending);
            if (domains is { } selection)
                PlaceDomains(selection.First, selection.Second, selection.Available, selection.Chosen, pressed, hover);
            if (skill.HasValue) _chooserSelected = skill.Value;
            if (IsAssociate) PlaceRecord(x, y, 0, pressed, checks >> 16);
            if (HasChoiceList || IsInformation) PlaceChooserRows(x, y, pressed, hover, pending);
            if (IsPortrait) PlacePortraits(x, y, pressed);
            if (pending && !IsPackageChoice && !IsSpells && !PendingCancel) focus = pressed = hover = -1;
            int marked = radio is >= 0 ? 1 << (FirstRadio + radio.Value) : 0;
            for (int slot = 0; slot < _controls.Length; ++slot)
            {
                if (!IsButton(slot)) continue;
                string clip;
                if (IsSpells && SpellLevelButton(slot))
                {
                    bool selected = slot - SpellFirst == _spellLevel;
                    clip = (checks & (1 << slot)) == 0 ? "disabled" : CheckClip(selected, pressed == slot, !selected && hover == slot);
                }
                else if (IsAttributes && slot >= AttributeDown)
                {
                    // ctl_cg_btn_skdn and ctl_cg_btn_skup have only up and down.
                    clip = pressed == slot && (checks & (1 << slot)) != 0 ? "down" : "up";
                }
                else if (HasChoiceList || IsPortrait || HasRadioChoices || IsAttributes || UsesFeatRows || IsScrollPopup || IsInformation)
                {
                    bool active = (checks & (1 << slot)) != 0;
                    if (HasRadioChoices && slot >= FirstRadio)
                    {
                        // CG_ALIGNMENT and CG_SCHOOL retain a programmatic check even on a disabled choice.
                        bool selected = (marked & (1 << slot)) != 0;
                        clip = CheckClip(selected, active && pressed == slot, active && !selected && hover == slot);
                    }
                    else clip = !active ? "disabled" : pressed == slot ? "down" : hover == slot ? "hilite" : "up";
                    if (!_placed || ((_enabled ^ checks) & (1 << slot)) != 0)
                    {
                        float light = active ? 1 : .5f;
                        TextSlots.SetColorDefault(_labels[slot], light, light, light, 1);
                    }
                }
                else if (IsGender && slot < 2)
                {
                    bool selected = (checks & (1 << slot)) != 0;
                    // ctl_btn_pre_178 has hilite only for an unselected choice.
                    clip = CheckClip(selected, pressed == slot, !selected && hover == slot);
                }
                else if (IsCheck(slot))
                    clip = CheckClip((checks & (1 << (slot - Check))) != 0, pressed == slot, hover == slot);
                else
                    clip = pending && slot != 2 ? "disabled" : pressed == slot ? "down" :
                        (slot != 2 || IsGender) && hover == slot ? "hilite" : "up";
                SetScrollClip(_controls[slot], clip);
            }
            for (int i = 0; i < _editors.Length; ++i) _editors[i]?.Focus(focus == FirstEdit + i);
            _focus = focus;
            _pending = pending;
            _checked = Role == Profile && checks != 0;
            if (Role is Filters or Gender) _checks = checks;
            if (HasRadioChoices) _checks = marked;
            if (HasChoiceList || IsPortrait || HasRadioChoices || IsAttributes || UsesFeatRows || IsScrollPopup || IsInformation) _enabled = checks;
            if (!_placed) HitFeed.Fold();
            _placed = true;
        }

        private bool PositionPanel(int x, int y, int extra)
        {
            int c = _camera.Index;
            int bottom = checked(y - extra), height = checked((int)_extent.W + extra);
            if (_placed && x == SceneDb.CamViewX[c] && bottom == SceneDb.CamViewY[c]) return false;
            DbCamera.SetViewPort(_camera, x, bottom, (int)_extent.Z, height);
            DbCamera.SetPosition(_camera, new(_extent.X * TextObjects.UnitPerPixel,
                -(_extent.Y + height) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[c]);
            _presents = _issued = 0;
            return true;
        }

        internal Vector4 Bounds(int slot)
        {
            RequireActive();
            if (slot == (IsAppearance ? AppearancePanel : IsList || IsChooser || IsCreation ? ListPanelSlot : Role == Details ? DetailsPanel : Panel))
                return new(0, 0, _extent.Z, _extent.W);
            if (IsAppearance && slot == AppearanceView) return AppearanceViewer;
            if (IsAppearance && slot == AppearanceBoard) return AppearanceBoardBounds();
            if (Role == Login && slot >= LoginChoice) return LoginDropBounds(slot);
            bool document = HasDescription &&
                (slot == DescriptionViewport || (uint)(slot - DescriptionThumb) < 6 || Role == FeatGroup && slot >= ChooserRowBase);
            bool list = (IsList || IsChooser || UsesFeatRows) && slot >= 28 || HasRecord && slot is >= 16 and <= 19 ||
                (HasChoiceList || IsPortrait || IsInformation) && slot is 28 or >= 40 and <= 45 or >= ChooserRowBase and < RecordRowBase ||
                HasCreationRecord && slot is 29 or 30 or >= 50 and <= 55 or >= 70 and <= 75 or >= RecordRowBase and < LobbyRowBase;
            bool biography = IsInformation && slot is 29 or >= 50 and <= 55;
            if (!list && !document && !biography && !HasSlot(slot)) throw new ArgumentOutOfRangeException(nameof(slot));
            HitFeed.Fold();
            Vector4 box;
            if (list)
            {
                box = IsList ? ListBounds(slot) : UsesFeatRows ? FeatBounds(slot) : ChooserBounds(slot);
                if (box == default) return box;
            }
            else if (document || biography)
            {
                box = biography ? BiographyBounds(slot) : DescriptionBounds(slot);
                if (box == default) return box;
            }
            else if (_controls[slot].IsNull || IsStatusMessage(slot) || IsSpells && slot >= SpellEmpty || Role == Details && slot is >= 4 and < FirstCheck)
            {
                DbId text = _labels[slot];
                var doc = TextObjects.Of(text)!;
                Vector3 pos = SceneDb.ObjPos[text.Index];
                box = new Vector4(pos.X, -pos.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
            }
            else
            {
                int b = _controls[slot].Index;
                box = SheetBox(SceneDb.HitObjBMin[b], SceneDb.HitObjBMax[b]);
            }
            box.X -= _extent.X;
            box.Y -= _extent.Y;
            return box;
        }

        internal int Pick(int x, int y)
        {
            RequireActive();
            if (!_placed || _presents == 0 || _pending && !IsPackageChoice && !IsSpells && !PendingCancel || (HasDescription || IsInformation) && !_railReady ||
                (HasChoiceList || IsPortrait || IsInformation) && !_chooserReady ||
                UsesFeatRows && (!_feats[0].Ready || !_feats[1].Ready)) return -1;
            if (Role == Login && _loginDrop?.Open == true) return PickLoginDrop(x, y);
            if (IsAppearance && _appearanceBoard >= 0) return PickAppearanceBoard(x, y, out _) ? AppearanceBoard : -1;
            DbId hit = CastPanel(_scene, _camera, x, y, out int part, out var point);
            if (_pending && PendingCancel)
                return (_enabled & 2) != 0 && (hit == _controls[1] || hit == _labels[1]) ? 1 : -1;
            if (IsAppearance) return PickAppearance(hit, point);
            if (IsInformation)
            {
                int rail = _descriptionRail.Pick(hit, part);
                if (rail >= 0) return rail == 0 ? 54 : 49 + rail;
                int voice = PickInformationVoice(x, y, hit, part);
                if (voice >= 0) return voice;
            }
            if (IsChooser) return PickChooser(x, y, hit, part);
            if (UsesFeatRows)
            {
                int feat = PickFeatLists(x, y, hit, part);
                if (feat >= 0) return feat;
            }
            if (HasCreationRecord)
            {
                int recordHit = PickRecord(x, y);
                if (recordHit >= 0) return recordHit;
            }
            if (HasChoiceList || IsPortrait)
            {
                int row = PickChooserRows(x, y, hit, part);
                if (IsPortrait && row >= ChooserRowBase && !_chooserRows[row - ChooserRowBase].Enabled) return 28;
                if (row >= 0) return row;
                if (hit == ChooserListBox) return 28;
                if (IsDomains && !hit.IsNull)
                {
                    int chosen = DomainHit(_domainChosen, hit, true);
                    if (chosen >= 0) return chosen;
                }
            }
            if (HasDescription) return PickDetails(x, y, hit, part);
            if (IsList) return PickList(x, y, hit, part);
            if (hit.IsNull) return -1;
            if (hit == _panel) return IsCreation ? ListPanelSlot : Panel;
            if (IsCheck(Check) && hit == _labels[CheckLabel]) return Check;
            if (Role == Filters && hit == _labels[NotFullLabel]) return NotFull;
            int slot = Array.IndexOf(_controls, hit);
            return slot >= 0 ? slot : Array.IndexOf(_labels, hit);
        }

        private PanelEditor Editor(int slot)
        {
            RequireActive();
            if (!_placed || !IsEdit(slot) || (Role == Login || IsAssociate || IsInformation) && (_presents == 0 || (_enabled & (1 << slot)) == 0) ||
                _editors[slot - FirstEdit] is not { } editor)
                throw new InvalidOperationException("Missing active browser editor.");
            return editor;
        }

        internal string? Input(string action, string text, int value, int mods, out string? copy)
        {
            copy = null;
            var editor = Editor(_focus);
            if (!editor.Focused || action is not ("key" or "insert"))
                throw new InvalidOperationException("Invalid browser edit input.");
            if (!ValidEditorInput(_focus, text))
            {
                if (Role is (Filters or Login or Associate or Information) && action == "insert") return "input_unrepresentable";
                throw new InvalidDataException("Browser input requires a single line in the active code page.");
            }
            var keys = WindowInputs.EditKeys;
            int beforeDelete = -1;
            if (Role is PlayerPassword or Filters or Login or Associate or Information)
            {
                var doc = TextObjects.Of(_labels[_focus])!;
                if (action == "insert" && text.Length == 0) return "input_unchanged";
                if (action == "insert" && !IsInformation)
                {
                    // Refuse the entire insertion before CX consumes a selection.
                    // Each admitted character takes one byte in the game document.
                    int total = EditSelect.Total(doc), anchor = Math.Min(doc.SelAnchor, total);
                    int selected = anchor < 0 ? 0 : Math.Abs(anchor - EditSelect.CaretAt(doc));
                    int limit = IsAssociate ? AssociateNameLimit : Role == Login ? LoginLimit(_focus) : Role == PlayerPassword ? PasswordLimit : ModuleLimit;
                    if (text.Length > limit - (total - selected)) return "input_limit";
                }
                else if (action == "key" && (value == keys.Backspace || value == keys.Delete)) beforeDelete = EditSelect.Total(doc);
            }
            // A password font only changes the glyphs. Never let a copy or cut
            // reach the shared editor's clipboard callback for this document.
            if (HasPassword && _focus == Password && action == "key" &&
                (mods & keys.CtrlMask) != 0 && (value == keys.C || value == keys.X)) return null;
            string? result = editor.Input(action, text, value, mods);
            if (beforeDelete >= 0 && EditSelect.Total(TextObjects.Of(_labels[_focus])!) == beforeDelete)
                return "input_unchanged";
            if (!HasPassword || _focus != Password) copy = result;
            return null;
        }

        internal void Pointer(int x, int y, string mode)
        {
            if (mode == "up" && _focus == -1) { RequireActive(); return; }
            var editor = Editor(_focus);
            if (_presents == 0) throw new InvalidOperationException("Unpresented browser editor.");
            editor.Pointer(_scene, _camera, x, y, mode);
        }

        internal string Content(int slot) => Editor(slot).Content(false);

        internal void RequestView()
        {
            RequireActive();
            if (!_placed || _requested || (HasDescription || IsInformation) && !_railReady)
                throw new InvalidOperationException("Invalid browser view request.");
            RequestGuiView(_scene, _camera);
            if (IsAppearance)
            {
                RequestAppearancePreview();
                if (_appearanceBoard >= 0) RequestGuiView(_boardScene, _boardCamera);
            }
            if (IsChooser)
            {
                RequestChooserRows();
                if (_chooserPage == 0) RequestRecordView();
                else RequestLobbyView();
            }
            if (HasCreationRecord) RequestRecordView();
            if (HasChoiceList || IsPortrait || IsInformation) RequestChooserRows();
            if (UsesFeatRows) RequestFeatLists();
            if (HasDescription) RequestDescription();
            if (IsList) RequestListRows();
            _requested = true;
        }

        internal void Presented(bool covered = false)
        {
            RequireActive();
            if (_requested && !covered && IsAppearance && _appearanceBoard >= 0 && DbGui.LastWhy is 'C' or 'd'
                && WaitingForBoard())
            {
                // The parent and preview were submitted. Let CX close this frame
                // normally. Only the final board layer is still awaiting its image.
                _requested = false;
                _presents = _issued = 0;
                return;
            }
            if (!_requested || !covered && (DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd')))
                throw new InvalidOperationException($"CX did not issue the browser view. role={Role} view={View} issued={DbGui.LastIssued} reason={DbGui.LastWhy}");
            _requested = false;
            // LastIssued belongs to the final scene, e.g. the covering OK panel.
            _issued = covered ? 0 : DbGui.LastIssued;
            if (IsAppearance) PresentedAppearancePreview(covered || _appearanceBoard >= 0);
            if (!covered) ProgressPresented();
            ++_presents;
        }

        internal object Stats
        {
            get
            {
                RequireActive();
                return new
                {
                    view = View, role = Role, scene = _scene.Value, camera = _camera.Value, panel = _panel.Value,
                    model = SceneDb.ObjModel[_panel.Index]?.Name, presents = _presents, issued = _issued,
                    progress = ProgressReceipt(),
                    focus = _focus, masked = Masked, checkedState = _checked, pending = _pending,
                    blankOnOpen = _blankOnOpen, enabled = _enabled, checks = _checks, description = DescriptionStats(),
                    page = _listPage.Value, pageModel = IsList ? SceneDb.ObjModel[_listPage.Index]?.Name : null,
                    pageParent = IsList ? SceneDb.ObjAttachTo[_listPage.Index].Value : 0u,
                    drop = Role == Login ? LoginDropStats : null,
                    chooser = IsChooser ? ChooserStats : null,
                    creation = IsCreation ? new { encouraged = _creationEncouraged, record = RecordStats } : null,
                    gender = IsGender ? DescriptionReceipt() : null,
                    alignment = Role == Alignment ? DescriptionReceipt() : null,
                    school = Role == School ? DescriptionReceipt() : null,
                    attributes = IsAttributes ? AttributeStats() : null,
                    race = IsRace ? ChooserStats : null,
                    classChoice = IsClassChoice ? ChooserStats : null,
                    packageChoice = IsPackageChoice ? ChooserStats : null,
                    skills = IsSkillChoice ? ChooserStats : null,
                    titleBytes = _levelUp && Role is Skills or Feats or Spells or Domains or School or Associate or LevelSummary && TextObjects.Of(_labels[4]) is { } title
                        ? EditSelect.Joined(title).Length : (int?)null,
                    domains = IsDomains ? ChooserStats : null,
                    feats = Role == Feats ? FeatStats() : null,
                    spells = IsSpells ? SpellStats() : null,
                    featPopup = IsFeatPopup ? FeatPopupStats() : null,
                    associate = IsAssociate ? ChooserStats : null,
                    appearance = IsAppearance ? AppearanceStats : null,
                    information = IsInformation && _placed ? InformationStats() : null,
                    okScroll = Role == OkScroll ? DescriptionReceipt() : null,
                    summary = Role == LevelSummary ? DescriptionReceipt() : null,
                    portrait = IsPortrait ? PortraitStats : null,
                    sort = _listSort, pages = _listPages, rows = IsList ? ListRowsStats : null,
                    controls = Enumerable.Range(0, _controls.Length).Where(HasSlot).Select(slot =>
                    {
                        DbId control = _controls[slot], text = _labels[slot];
                        DbId subject = control.IsNull ? text : control;
                        return new
                        {
                            slot, model = control.IsNull ? null : SceneDb.ObjModel[control.Index]?.Name,
                            button = control.Value, text = text.Value, parent = SceneDb.ObjAttachTo[subject.Index].Value,
                            clip = IsButton(slot) || IsStatusMessage(slot) || Role == Details && slot is >= FirstCheck and < Description
                                ? DbAnim.CurrentAnimation(control) : null,
                            // Presence is enough. A masked vertex count would reveal input length.
                            visible = SceneDb.ObjVisible[subject.Index],
                            drawn = TextObjects.Of(text) is { QuadVerts: > 0 } && SceneDb.ObjVisible[text.Index]
                        };
                    }).ToArray()
                };
            }
        }

        private static void ClearBrowserEdit(TextDoc doc)
        {
            TextObjects.DeleteText(doc);
            // CX pools line storage. Include any tail left by an earlier,
            // longer value when retiring or replacing a profile document.
            foreach (var line in doc.Lines)
                if (line != null) Array.Clear(line.Bytes);
        }

        public void Dispose()
        {
            if (_disposed) return;
            _placed = _requested = false;
            ReleaseProgress();
            foreach (var editor in _editors) editor?.Close();
            if (Role == Login)
            {
                if (TextObjects.Of(_labels[LoginHelp]) is { } help) _ = EditSelect.Joined(help);
                ReleaseLoginDrop();
            }
            if (HasDescription || IsInformation) _descriptionRail.Release();
            if (IsAppearance) ReleaseAppearance();
            if (HasChoiceList || IsPortrait || IsInformation) ReleaseChooserRows();
            foreach (var list in _feats) list.Release();
            if (IsChooser) ReleaseChooser();
            if (HasCreationRecord) ReleaseRecord();
            if (IsList) ReleaseListRows();
            _focus = -1;
            for (int slot = 0; slot < _labels.Length; ++slot)
            {
                var label = _labels[slot];
                if (TextObjects.Of(label) is not { } doc) continue;
                if (IsEdit(slot)) ClearBrowserEdit(doc);
                TextObjects.Destroy(label);
            }
            if (SceneDb.Cameras.Valid(_descriptionCamera)) DestroySceneCamera(_descriptionCamera);
            if (SceneDb.Scenes.Valid(_descriptionScene)) DestroyScene(_descriptionScene);
            // DescEdit is the parent of all three single-line controls.
            if (IsInformation)
                for (int i = FirstEdit; i < Biography; ++i)
                    if (SceneDb.Objects.Valid(_controls[i])) DestroyModelObject(_controls[i]);
            // A field can be attached to an earlier field (MaxLevelEdit).
            for (int i = _controls.Length - 1; i >= 0; --i)
                if (SceneDb.Objects.Valid(_controls[i])) DestroyModelObject(_controls[i]);
            if (SceneDb.Objects.Valid(_listPage)) DestroyModelObject(_listPage);
            if (SceneDb.Objects.Valid(_panel)) DestroyModelObject(_panel);
            if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera);
            if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene);
            _disposed = true;
        }
    }
}
