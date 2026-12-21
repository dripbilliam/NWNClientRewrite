using System.Numerics;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Login = 11, LoginPlayer = 5;
        private const int LoginTitle = 11, LoginInfo = 12, LoginHelp = 16;
        private const int LoginNameLimit = 32, LoginKeyLimit = 41;

        internal bool LoginPlaced => Role == Login && !_disposed && _placed;

        // This is NWNAnalog's profile manager, separate from the game's
        // player-name prompt. Both use the installed multiplayer frame.
        private void CreateLogin()
        {
            GffStruct form = JournalGui(_catalog, "multi_login");
            var profile = JournalChildren(form);
            var filters = JournalChildren(JournalGui(_catalog, "serverlist_filt"));
            string model = JournalName(form, "Obj_ResRef");
            if (form.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_vidopts", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid profile manager panel.");
            // CX identifies the installed overlay by its case-sensitive scene name.
            (_scene, _camera) = MapScene(model.ToLowerInvariant());
            _panel = PartyControl(model, _scene);
            HitFeed.Fold();
            _extent = SheetBox(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMax[_panel.Index]);
            _extent.Z = MathF.Round(_extent.Z);
            _extent.W = MathF.Round(_extent.W);

            // Only NWNAnalog's additional controls have client-defined layout.
            // Anchor to the panel's installed root, and let CX measure the
            // models, attach their captions and own all control hits.
            const float unit = TextObjects.UnitPerPixel;
            int anchor = JournalAnchor(_panel, model);
            GffStruct edit = profile["PNameEditBox"], small = profile["OkButton"];
            GffStruct button = filters["OkButton"], label = profile["TGuiLabel"];
            SetScrollClip(AttachBrowserControl(2, profile["XButton"], _panel), "up");
            CreateText(LoginTitle, profile["TGuiLabel1"], _panel);
            SetFreeOptionsCaption(_labels[LoginTitle], "Login profiles", null);
            Caption(LoginInfo, 33, 36, "Save a player name and CD key together, then choose which login to use.");
            Control(LoginSelector, filters["ModuleEdit"], 0, 76);
            Control(6, small, 1, 65, "New profile");

            Caption(13, 113, 18, "Profile name");
            Control(FirstEdit, edit, .5f, 132);
            Caption(14, 159, 18, "Player name");
            Control(LoginPlayer, edit, .5f, 178);
            Caption(15, 205, 18, "CD key");
            Control(Password, edit, .5f, 224);
            Caption(LoginHelp, 254, 52, "");
            Caption(Status, 307, 38, "");
            Control(0, button, 0, _extent.W - 102, "Save and use");
            Control(7, button, 1, _extent.W - 102, "Use selected");
            Control(9, button, 0, _extent.W - 54, "Delete profile");
            Control(1, filters["CancelButton"], 1, _extent.W - 54, "Close");
            HitFeed.Fold();

            void Control(int slot, GffStruct source, float align, float top, string? caption = null)
            {
                bool field = IsEdit(slot) || slot == LoginSelector;
                if (source.Get("Obj_Type")?.Integer != (field ? 8 : 9))
                    throw new InvalidDataException($"Invalid profile control {slot}.");
                DbId control = _controls[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _scene);
                ObjectSlots.AttachAt(control, Facade.ObjectShell(control), _panel, anchor, SceneDb.AttachTranslate);
                // Measure the installed model at the anchor. Translate
                // attachment slots can still carry a prior panel's offset
                // until the owner explicitly supplies the new placement.
                if (TextSlots.SetPositionOffset(control, Vector3.Zero) == 0)
                    throw new InvalidOperationException("CX refused the profile control origin.");
                if (!field) SetScrollClip(control, "up");
                DbAnim.ComposeFor(control);
                HitFeed.Fold();
                Vector4 box = SheetBox(SceneDb.HitObjBMin[control.Index], SceneDb.HitObjBMax[control.Index]);
                float inset = slot is 0 or 1 or 7 or 9 ? 32 : 14;
                float left = inset + (_extent.Z - inset * 2 - box.Z) * align;
                Place(control, box, left, top, JournalNumber(source, "Obj_Z"));
                if (slot == LoginSelector) return; // CX.Ui.Dropdown owns the choice caption.
                CreateText(slot, source, control);
                if (caption != null) SetStoreText(_labels[slot], caption, false);
            }

            void Caption(int slot, float top, float height, string value)
            {
                DbId text = _labels[slot] = TextObjects.Create(_scene, -1);
                if (label.Get("Obj_Caption")?.Struct is not { } caption)
                    throw new InvalidDataException("Missing profile label style.");
                ConfigureDialogText(text, label, caption, _panel, true, true);
                float margin = slot is 13 or 14 or 15 ? 55 : 16;
                TextSlots.SetMaxWidth(text, (_extent.Z - 2 * margin) * unit);
                TextSlots.SetMaxHeight(text, height * unit);
                Place(text, default, margin, top, JournalNumber(label, "Obj_Label_Z"));
                if (value.Length > 0) SetStoreText(text, value, true);
            }

            void Place(DbId id, Vector4 box, float left, float top, float depth)
            {
                if (TextSlots.SetPositionOffset(id, new((_extent.X + left - box.X) * unit,
                    (box.Y - _extent.Y - top) * unit, depth)) == 0)
                    throw new InvalidOperationException("CX refused profile control placement.");
                DbAnim.ComposeFor(id);
            }
        }

        private static int LoginLimit(int slot) => slot == Password ? LoginKeyLimit : LoginNameLimit;

        internal void BlurEditors()
        {
            foreach (PanelEditor? editor in _editors) editor?.Focus(false);
            _focus = -1;
        }

        internal void PlaceLogin(int x, int y, int pressed, int hover, int focus, int enabled, int selected)
        {
            RequireActive();
            if (Role != Login || _requested || (enabled >> (LoginSelector + 1)) != 0 || (enabled & (1 << Panel)) != 0 || selected < -1 ||
                !Valid(pressed) || !Valid(hover) || focus != -1 && (!IsEdit(focus) || !Active(focus)))
                throw new InvalidDataException("Invalid profile manager control state.");
            if (_editors.Any(editor => editor == null) || _blankOnOpen != true)
                throw new InvalidOperationException("Incomplete profile manager publication.");
            PositionPanel(x, y, 0);
            for (int slot = 0; slot <= LoginSelector; ++slot)
            {
                if (IsEdit(slot))
                    _editors[slot - FirstEdit]!.Focus(slot == focus);
                if (!IsButton(slot)) continue;
                SetScrollClip(_controls[slot], !Active(slot) && slot != 2 ? "disabled" :
                    Active(slot) && slot == pressed ? "down" : Active(slot) && slot != 2 && slot == hover ? "hilite" : "up");
            }
            _focus = focus;
            _enabled = enabled;
            if (!_placed) HitFeed.Fold();
            _placed = true;
            PlaceLoginDrop(enabled, selected);

            static bool Valid(int slot) => slot == -1 || slot is >= 0 and <= LoginSelector and not Panel;
            bool Active(int slot) => (enabled & (1 << slot)) != 0;
        }
    }
}
