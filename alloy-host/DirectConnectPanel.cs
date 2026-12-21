using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // DIRECTCONNECT is a modal pregame scene. The browser owns its connection
    // and view lease and takes back the two values only on actual submission.
    internal sealed class DirectConnectPanel : IDisposable
    {
        private const int Address = 3, Password = 4, Panel = 8;
        private static readonly string[] Tags =
        [
            "OkButton", "CancelButton", "XButton", "IPEditBox", "PasswordEditBox",
            "TGuiLabel", "PasswordLabel", "TGuiLabel2"
        ];

        private readonly SessionCatalog _catalog;
        private readonly DbId[] _controls = new DbId[5], _labels = new DbId[Tags.Length];
        private readonly int[] _refs = new int[Tags.Length];
        private readonly PanelEditor?[] _editors = new PanelEditor?[2];
        private DbId _scene, _camera, _panel;
        private Vector4 _extent;
        private int _maskFont = -1, _focus = -1, _presents, _issued;
        private bool _placed, _requested, _disposed;

        internal int View { get; }

        internal DirectConnectPanel(SessionCatalog catalog, int view)
        {
            ArgumentNullException.ThrowIfNull(catalog);
            if (view < 0 || !GuiPass.Capturing || !ReferenceEquals(TexRegistry.SessionSource, catalog))
                throw new InvalidOperationException("Missing CX Direct Connect view, GUI pass or catalog.");
            View = view;
            _catalog = catalog;
            Array.Fill(_refs, -1);
            try { Create(); RequireActive(); }
            catch { Dispose(); throw; }
        }

        private void Create()
        {
            byte[] data = _catalog.Read("directconnect", 2047) ?? throw new InvalidDataException("Missing directconnect.gui.");
            if (Gff.TryParse(data, out string? why) is not { FileType: "GUI " } gui)
                throw new InvalidDataException($"Invalid directconnect.gui: {why}");
            GffStruct root = gui.Top;
            string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
            if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_util_ok", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid Direct Connect panel.");
            var children = JournalChildren(root);
            (_scene, _camera) = MapScene(model.ToUpperInvariant());
            _panel = PartyControl(model, _scene);
            for (int slot = 0; slot < Tags.Length; ++slot)
            {
                bool edit = slot is Address or Password;
                int type = slot switch { 0 or 1 => 9, 2 => 1, Address or Password => 8, _ => 5 };
                if (!children.TryGetValue(Tags[slot], out var source) ||
                    source.Get("Obj_Type")?.Integer != type ||
                    !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid Direct Connect control {Tags[slot]}.");
                DbId owner = _panel;
                if (slot < _controls.Length)
                {
                    owner = _controls[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _scene);
                    int part = JournalAnchor(_panel, JournalName(source, "Obj_Parent_Hook"));
                    ObjectSlots.AttachAt(owner, Facade.ObjectShell(owner), _panel, part, SceneDb.AttachTranslate);
                    PvpOffset(owner, source, "Obj_");
                    if (!edit) SetScrollClip(owner, "up");
                    if (slot == 2) continue;
                }
                if (source.Get("Obj_Caption")?.Struct is not { } caption ||
                    caption.Get("Obj_StrRef")?.Integer is not long strref)
                    throw new InvalidDataException($"Missing Direct Connect caption {Tags[slot]}.");
                if (!edit)
                    _refs[slot] = strref is >= 0 and <= int.MaxValue ? (int)strref :
                        throw new InvalidDataException($"Invalid Direct Connect string reference {Tags[slot]}.");
                // Both single-line controls need CX's wrapped document to keep
                // the caret in view without truncating a long pasted value.
                DbId text = _labels[slot] = TextObjects.Create(_scene, edit ? -1 : 1);
                ConfigureDialogText(text, source, caption, owner, type == 5, edit);
                if (slot == Password)
                {
                    _maskFont = TextSlots.SetFontPassword(text, JournalName(caption, "AurString_Font"), (byte)'*');
                    if (_maskFont < 0) throw new InvalidDataException("CX refused the Direct Connect password font.");
                }
            }
            HitFeed.Fold();
            Vector3 lo = SceneDb.HitObjBMin[_panel.Index], hi = SceneDb.HitObjBMax[_panel.Index];
            foreach (var control in _controls)
            {
                lo = Vector3.Min(lo, SceneDb.HitObjBMin[control.Index]);
                hi = Vector3.Max(hi, SceneDb.HitObjBMax[control.Index]);
            }
            _extent = SheetBox(lo, hi);
            _extent.Z = MathF.Ceiling(_extent.Z);
            _extent.W = MathF.Ceiling(_extent.W);
        }

        private bool Masked => _maskFont >= 0 && TextSlots.GetCurrentFontIndex(_labels[Password]) == _maskFont;

        private void RequireActive()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (!ReferenceEquals(TexRegistry.SessionSource, _catalog) || !GuiPass.Capturing ||
                !SceneDb.Scenes.Valid(_scene) || !SceneDb.Cameras.Valid(_camera) || SceneDb.CamScene[_camera.Index] != _scene ||
                !SceneDb.Objects.Valid(_panel) || SceneDb.ObjScene[_panel.Index] != _scene || !Masked)
                throw new InvalidOperationException("Stale or unmasked CX Direct Connect panel.");
            for (int slot = 0; slot < Tags.Length; ++slot)
            {
                DbId parent = slot < _controls.Length ? _controls[slot] : _panel;
                if (slot < _controls.Length && (!SceneDb.Objects.Valid(parent) ||
                    SceneDb.ObjScene[parent.Index] != _scene || SceneDb.ObjAttachTo[parent.Index] != _panel))
                    throw new InvalidOperationException($"Detached Direct Connect control {Tags[slot]}.");
                if (slot == 2) continue;
                var text = _labels[slot];
                if (TextObjects.Of(text) == null || SceneDb.ObjScene[text.Index] != _scene ||
                    SceneDb.ObjAttachTo[text.Index] != parent)
                    throw new InvalidOperationException($"Detached Direct Connect caption {Tags[slot]}.");
            }
        }

        internal int Reference(int slot)
        {
            RequireActive();
            if ((uint)slot >= _refs.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            return _refs[slot];
        }

        private static void CheckEdit(string text)
        {
            if (text.AsSpan().ContainsAny('\r', '\n', '\0') || text.Any(c => !WindowInputs.HasGameByte(c)))
                throw new InvalidDataException("Direct Connect requires a single line in the active code page.");
        }

        internal void Label(int slot, string text)
        {
            RequireActive();
            if ((uint)slot >= _labels.Length || _labels[slot].IsNull)
                throw new ArgumentOutOfRangeException(nameof(slot));
            DbId id = _labels[slot];
            if (slot is not (Address or Password))
            {
                if (string.IsNullOrWhiteSpace(text)) throw new InvalidDataException("Empty Direct Connect caption.");
                if (slot >= 5) SetFreeOptionsCaption(id, text, null);
                else SetStoreText(id, text, false);
                return;
            }

            int index = slot - Address;
            if (_placed || _editors[index] != null)
                throw new InvalidOperationException("Direct Connect editor already initialized.");
            CheckEdit(text);
            var doc = TextObjects.Of(id)!;
            byte[] bytes = PanelTextBytes(text);
            try
            {
                TextSlots.SetText(id, bytes);
                if (!EditSelect.Joined(doc).SequenceEqual(bytes))
                    throw new InvalidDataException("Incomplete Direct Connect editor content.");
                TextSlots.RefreshDisplay(id);
                TextObjects.ShowAsManyLines(doc);
                DbAnim.ComposeFor(id);
                _editors[index] = new PanelEditor(id);
            }
            finally { Array.Clear(bytes); }
        }

        internal void Place(int x, int y, int pressed, int hover, int focus)
        {
            RequireActive();
            if (pressed is < -1 or > 2 || hover is < -1 or > 2 || focus is not (-1 or Address or Password))
                throw new InvalidDataException("Invalid Direct Connect control state.");
            if (!_placed)
            {
                if (_editors[0] == null || _editors[1] == null)
                    throw new InvalidOperationException("Missing Direct Connect edit inputs.");
                for (int slot = 0; slot < _labels.Length; ++slot)
                    if (_refs[slot] >= 0 && TextObjects.Of(_labels[slot]) is not { LineCount: > 0 })
                        throw new InvalidOperationException($"Missing Direct Connect label {Tags[slot]}.");
            }
            int c = _camera.Index;
            if (!_placed || x != SceneDb.CamViewX[c] || y != SceneDb.CamViewY[c])
            {
                DbCamera.SetViewPort(_camera, x, y, (int)_extent.Z, (int)_extent.W);
                DbCamera.SetPosition(_camera, new(_extent.X * TextObjects.UnitPerPixel,
                    -(_extent.Y + _extent.W) * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[c]);
                _presents = _issued = 0;
            }
            for (int slot = 0; slot < 3; ++slot)
                SetScrollClip(_controls[slot], pressed == slot ? "down" : slot < 2 && hover == slot ? "hilite" : "up");
            _editors[0]!.Focus(focus == Address);
            _editors[1]!.Focus(focus == Password);
            _focus = focus;
            if (!_placed) HitFeed.Fold();
            _placed = true;
        }

        internal Vector4 Bounds(int slot)
        {
            RequireActive();
            if (slot == Panel) return new(0, 0, _extent.Z, _extent.W);
            if ((uint)slot >= Tags.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            HitFeed.Fold();
            int b = (slot < _controls.Length ? _controls[slot] : _labels[slot]).Index;
            Vector4 box = SheetBox(SceneDb.HitObjBMin[b], SceneDb.HitObjBMax[b]);
            box.X -= _extent.X;
            box.Y -= _extent.Y;
            return box;
        }

        internal int Pick(int x, int y)
        {
            RequireActive();
            if (!_placed || _presents == 0) return -1;
            DbId hit = CastPanel(_scene, _camera, x, y, out _);
            if (hit.IsNull) return -1;
            if (hit == _panel) return Panel;
            int slot = Array.IndexOf(_controls, hit);
            return slot >= 0 ? slot : Array.IndexOf(_labels, hit);
        }

        private PanelEditor Editor(int slot)
        {
            RequireActive();
            if (!_placed || slot is not (Address or Password) || _editors[slot - Address] is not { } editor)
                throw new InvalidOperationException("Missing active Direct Connect editor.");
            return editor;
        }

        internal string? Input(string action, string text, int value, int mods)
        {
            var editor = Editor(_focus);
            if (!editor.Focused || action is not ("key" or "insert"))
                throw new InvalidOperationException("Invalid Direct Connect edit input.");
            CheckEdit(text);
            // A password font only changes the glyphs. Never let a copy or cut
            // reach the shared editor's clipboard callback for this document.
            if (_focus == Password && action == "key" &&
                (mods & CX.Engine.SdlKeymod.Ctrl) != 0 && value is 'c' or 'x' or 'C' or 'X') return null;
            string? copy = editor.Input(action, text, value, mods);
            return _focus == Password ? null : copy;
        }

        internal void Pointer(int x, int y, string mode)
        {
            if (mode == "up" && _focus == -1) { RequireActive(); return; }
            var editor = Editor(_focus);
            if (_presents == 0) throw new InvalidOperationException("Unpresented Direct Connect editor.");
            editor.Pointer(_scene, _camera, x, y, mode);
        }

        internal string Content(int slot) => Editor(slot).Content(false);

        internal void RequestView()
        {
            RequireActive();
            if (!_placed || _requested) throw new InvalidOperationException("Invalid Direct Connect view request.");
            RequestGuiView(_scene, _camera);
            _requested = true;
        }

        internal void Presented()
        {
            RequireActive();
            if (!_requested || DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd'))
                throw new InvalidOperationException("CX did not issue the Direct Connect view.");
            _requested = false;
            _issued = DbGui.LastIssued;
            ++_presents;
        }

        internal object Stats
        {
            get
            {
                RequireActive();
                return new
                {
                    view = View, scene = _scene.Value, camera = _camera.Value, panel = _panel.Value,
                    model = SceneDb.ObjModel[_panel.Index]?.Name, presents = _presents, issued = _issued,
                    focus = _focus, masked = Masked,
                    controls = Enumerable.Range(0, Tags.Length).Select(slot =>
                    {
                        DbId control = slot < _controls.Length ? _controls[slot] : default;
                        return new
                        {
                            slot, model = control.IsNull ? null : SceneDb.ObjModel[control.Index]?.Name,
                            clip = slot < 3 ? DbAnim.CurrentAnimation(control) : null,
                            // Presence is enough. A masked vertex count would reveal input length.
                            drawn = TextObjects.Of(_labels[slot]) is { QuadVerts: > 0 }
                        };
                    }).ToArray()
                };
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _placed = _requested = false;
            foreach (var editor in _editors) editor?.Close();
            _focus = -1;
            for (int slot = 0; slot < _labels.Length; ++slot)
            {
                var label = _labels[slot];
                if (TextObjects.Of(label) is not { } doc) continue;
                if (slot is Address or Password)
                {
                    TextObjects.DeleteText(doc);
                    // CX pools its line storage. Clear the retired input bytes
                    // including any tail left by an earlier, longer value.
                    foreach (var line in doc.Lines)
                        if (line != null) Array.Clear(line.Bytes);
                }
                TextObjects.Destroy(label);
            }
            foreach (var control in _controls)
                if (SceneDb.Objects.Valid(control)) DestroyModelObject(control);
            if (SceneDb.Objects.Valid(_panel)) DestroyModelObject(_panel);
            if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera);
            if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene);
            _disposed = true;
        }
    }
}
