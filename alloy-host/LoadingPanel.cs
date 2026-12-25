using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // Owned by one loading admission and its attached catalog, including
    // the interval before a world camera and controlled actor are available.
    internal sealed class LoadingPanel : IDisposable
    {
        private static readonly string[] Tags = ["TitleLabel", "DescLabel", "TipLabel"];
        private const string CancelModel = "ctl_btn_pre_176";
        private const float Unit = TextObjects.UnitPerPixel;
        private readonly SessionCatalog _source;
        private readonly DbId[] _labels = new DbId[Tags.Length];
        private DbId _scene, _camera, _panel, _bar, _cancel, _caption, _badge, _recording;
        private Vector4 _buttonBox;
        private int _width, _height, _parts, _presents, _issued;
        private string _art = "";
        private float _percent, _engineStatus;
        private nint _boundBar;
        private bool _compact, _placed, _requested, _disposed, _canHit;

        internal LoadingPanel(SessionCatalog source)
        {
            _source = source;
            if (!ReferenceEquals(TexRegistry.SessionSource, source) || !GuiPass.Capturing)
                throw new InvalidOperationException("Missing CX loading catalog or GUI pass.");
            try
            {
                var root = JournalGui(source, "load_screen");
                string name = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
                if (root.Get("Obj_Type")?.Integer != 3)
                    throw new InvalidDataException("Invalid LOAD_SCREEN panel.");
                var children = JournalChildren(root);
                GffStruct Child(string tag, int type)
                {
                    if (!children.TryGetValue(tag, out var child) || child.Get("Obj_Type")?.Integer != type ||
                        !JournalName(child, "Obj_Parent").Equals(parent, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException($"Missing LOAD_SCREEN control {tag}.");
                    return child;
                }

                (_scene, _camera) = MapScene(name.ToUpperInvariant());
                _panel = PartyControl(name, _scene);
                var bar = Child("LoadBar", 0);
                _bar = PartyControl(JournalName(bar, "Obj_ResRef"), _scene);
                int anchor = JournalAnchor(_panel, JournalName(bar, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(_bar, Facade.ObjectShell(_bar), _panel, anchor, SceneDb.AttachTranslate);
                PvpOffset(_bar, bar, "Obj_");
                for (int i = 0; i < Tags.Length; ++i)
                {
                    var field = Child(Tags[i], 5);
                    if (field.Get("Obj_Caption")?.Struct is not { } style)
                        throw new InvalidDataException($"Missing LOAD_SCREEN caption {Tags[i]}.");
                    bool wrap = i == 2;
                    _labels[i] = TextObjects.Create(_scene, wrap ? -1 : 1);
                    ConfigureDialogText(_labels[i], field, style, _panel, true, wrap);
                }

                // The client's return action is not a child of LOAD_SCREEN.
                // Its own native button and compact label survive hiding the art.
                var tip = children[Tags[2]];
                var caption = tip.Get("Obj_Caption")?.Struct ??
                    throw new InvalidDataException("Missing LOAD_SCREEN caption style.");
                _cancel = PartyControl(CancelModel, _scene);
                SetScrollClip(_cancel, "up");
                _caption = TextObjects.Create(_scene, -1);
                ConfigureDialogText(_caption, tip, caption, _cancel, false, true);
                _badge = TextObjects.Create(_scene, 1);
                if (_badge.IsNull || TextSlots.SetFont(_badge, JournalName(caption, "AurString_Font")) < 0)
                    throw new InvalidDataException("Missing loading badge font.");
                TextSlots.AttachToPart(_badge, _cancel, JournalAnchor(_cancel, CancelModel), 1);
                TextSlots.SetTextWrapping(_badge, false);
                TextSlots.SetAlignment(_badge, 0);
                TextSlots.SetAlignmentVertical(_badge, .5f);
                TextSlots.SetMaxWidth(_badge, 0);
                HitFeed.Fold();
                _buttonBox = SheetBox(SceneDb.HitObjBMin[_cancel.Index], SceneDb.HitObjBMax[_cancel.Index]);
                TextSlots.SetMaxHeight(_badge, _buttonBox.W * Unit);
                SetStoreText(_badge, WindowInputs.EncodeChat("Loading area…"), false);
                // CX suppresses UiHost windows while the loading bar owns the
                // screen. Put the same notice on LOAD_SCREEN for that interval.
                if (LiveClient.RecordingLoads)
                {
                    _recording = TextObjects.Create(_scene, -1);
                    if (_recording.IsNull || TextSlots.SetFont(_recording, JournalName(caption, "AurString_Font")) < 0)
                        throw new InvalidDataException("Missing loading notice font.");
                    TextSlots.SetColorDefault(_recording, 1, 1, 0, 1);
                    TextSlots.SetTextWrapping(_recording, true);
                    TextSlots.SetAlignment(_recording, 0);
                    TextSlots.SetAlignmentVertical(_recording, 0);
                }
                RequireActive();
                nint shell = Facade.ObjectShell(_bar);
                if (!RustHost.LoadBarStandalone(shell, true))
                    throw new InvalidOperationException("CX already owns a loading bar.");
                _boundBar = shell;
            }
            catch { Dispose(); throw; }
        }

        private void RequireActive()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (!ReferenceEquals(TexRegistry.SessionSource, _source) || !GuiPass.Capturing ||
                !SceneDb.Scenes.Valid(_scene) || !SceneDb.Cameras.Valid(_camera) || SceneDb.CamScene[_camera.Index] != _scene ||
                !Attached(_panel, default) || !Attached(_bar, _panel) || !Attached(_cancel, default) ||
                !Attached(_caption, _cancel) || !Attached(_badge, _cancel) || Facade.ObjectShell(_bar) == 0)
                throw new InvalidOperationException("Stale CX loading panel.");
            if (LiveClient.RecordingLoads ? !Attached(_recording, default) : !_recording.IsNull)
                throw new InvalidOperationException("Stale loading recording notice.");
            foreach (var id in _labels)
                if (!Attached(id, _panel)) throw new InvalidOperationException("Detached LOAD_SCREEN label.");

            bool Attached(DbId id, DbId parent) => SceneDb.Objects.Valid(id) &&
                SceneDb.ObjScene[id.Index] == _scene && SceneDb.ObjAttachTo[id.Index] == parent;
        }

        private TexId ArtTexture()
        {
            int first = SceneDb.ObjPartFirst[_panel.Index], found = 0;
            TexId image = default;
            for (int p = first; p < first + SceneDb.ObjPartCount[_panel.Index]; ++p)
            {
                if (SceneDb.PartTexId[p * 4] == 0) continue;
                TexId tex = SceneDb.PartTex(p, 0);
                if (TexRegistry.Final(tex) || !TexRegistry.ResrefOf(tex).Equals(_art, StringComparison.OrdinalIgnoreCase) ||
                    !image.IsNull && image != tex)
                    throw new InvalidDataException($"Unavailable LOAD_SCREEN bitmap {_art} ({TexRegistry.StateOf(tex)}).");
                image = tex;
                ++found;
            }
            if (found == 0 || found != _parts)
                throw new InvalidDataException($"Missing LOAD_SCREEN gui_replace01 binding for {_art}.");
            return image;
        }

        internal bool ArtReady
        {
            get
            {
                RequireActive();
                return TexRegistry.Resident(ArtTexture());
            }
        }

        internal void Update(string art, string title, string description, string tip, float percent,
                             bool compact, bool hover, bool pressed)
        {
            RequireActive();
            if (_requested || !float.IsFinite(percent) || percent is < 0 or > 100 ||
                string.IsNullOrWhiteSpace(art) || art.Length > 16 || !System.Text.Ascii.IsValid(art))
                throw new InvalidDataException("Invalid loading state or bitmap.");
            if (!art.Equals(_art, StringComparison.OrdinalIgnoreCase))
            {
                _parts = ObjectTex.Replace(_panel, "gui_replace01", art, kind: TexKind.Plain);
                _art = art;
            }
            _ = ArtTexture();
            _percent = percent;
            if (_boundBar == 0 || _boundBar != Facade.ObjectShell(_bar) || LoadScreen.Bar() != _boundBar)
                throw new InvalidOperationException("CX lost its loading bar.");
            _engineStatus = LoadScreen.EngineStatus(_boundBar, percent, LightmapBake.AreaHoldAvailable);
            // CGuiStatusBar::SetStatus samples the percentage animation at percent / 30.
            MemberPose(_bar, "percentage", _engineStatus / 30f);
            ShowNoteObject(_bar, !compact);
            ShowNoteObject(_panel, !compact);
            // DescLabel accepts only one line. Supply the detail, including
            // any failure message, to the wrapping TipLabel before the hint.
            int newline = description.IndexOf('\n');
            if (newline >= 0)
            {
                string detail = description[(newline + 1)..];
                tip = tip.Length == 0 ? detail : detail + "\n" + tip;
                description = description[..newline];
            }
            for (int i = 0; i < _labels.Length; ++i)
            {
                ShowNoteObject(_labels[i], !compact);
                if (!compact)
                    SetStoreText(_labels[i], WindowInputs.EncodeChat(i switch { 0 => title, 1 => description, _ => tip }), i == 2);
            }
            ShowNoteObject(_badge, compact);
            SetScrollClip(_cancel, pressed ? "down" : hover ? "hilite" : "up");
            SetStoreText(_caption, compact ? "Cancel" : "Back to server selection", true);
            if (_compact != compact) _placed = _canHit = false;
            _compact = compact;
        }

        internal void RequestView()
        {
            RequireActive();
            if (_requested || _art.Length == 0) throw new InvalidOperationException("Invalid loading view request.");
            var (width, height) = WindowInputs.PanelViewport();
            if (width <= 0 || height <= 0) throw new InvalidOperationException("Missing loading viewport.");
            if (!_placed || width != _width || height != _height)
            {
                _canHit = false;
                _width = width;
                _height = height;
                // The panel has a full-screen surround; its model bounds are not a window size.
                DbCamera.SetViewPort(_camera, 0, 0, width, height);
                DbCamera.SetPosition(_camera, new(-width * .5f * Unit, -height * .5f * Unit, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[_camera.Index]);
                float left = -_buttonBox.Z * .5f, top = height * .5f - 16 - _buttonBox.W;
                if (_compact)
                {
                    float offset = TextSlots.GetLinePixelWidth(_badge, 0) + 12;
                    if (!(offset > 12) || TextSlots.SetPositionOffset(_badge,
                            new((_buttonBox.X - offset) * Unit, -_buttonBox.Y * Unit, .1f)) == 0)
                        throw new InvalidDataException("Missing CX compact loading caption.");
                    left = -width * .5f + 16 + offset;
                    top = -height * .5f + 16;
                }
                MapPose(_cancel, new((left - _buttonBox.X) * Unit, (_buttonBox.Y - top) * Unit, 2), Quaternion.Identity);
                DbAnim.ComposeFor(_caption);
                DbAnim.ComposeFor(_badge);
                if (!_recording.IsNull)
                {
                    PlaceNotice(_recording, WindowInputs.EncodeChat(RecordingNotice.Message), width, height,
                        _compact ? 16 + _buttonBox.W + 8 : 40);
                }
                HitFeed.Fold();
                _placed = true;
            }
            RequestGuiView(_scene, _camera);
            _requested = true;
        }

        internal static void PlaceNotice(DbId id, ReadOnlySpan<byte> message, int width, int height, float y)
        {
            TextSlots.SetPosition(id, new((12 - width * .5f) * Unit, (height * .5f - y) * Unit, 2));
            TextSlots.SetMaxWidth(id, Math.Max(1, width - 24) * Unit);
            TextSlots.SetMaxHeight(id, Math.Max(1, height - y) * Unit);
            // RefreshDisplay only remeasures existing lines. Supply the message
            // after sizing so CX wraps it afresh on compact and resize edges.
            TextSlots.SetText(id, message);
            if (TextObjects.Of(id) is not { } doc || !EditSelect.Joined(doc).SequenceEqual(message))
                throw new InvalidDataException("Incomplete loading notice.");
            TextSlots.RefreshDisplay(id);
            DbAnim.ComposeFor(id);
        }

        internal void Presented()
        {
            RequireActive();
            if (!_requested || DbGui.LastWhy is not ('C' or 'd'))
                throw new InvalidOperationException($"CX refused the loading view. {DbGui.Stats()}");
            _requested = false;
            _issued = DbGui.LastIssued;
            bool ready = ArtReady;
            if (_issued <= 0 && (_compact || ready))
                throw new InvalidOperationException($"CX issued no loading controls. {DbGui.Stats()}");
            _canHit = _issued > 0 && ResidentPanelRecipe(_cancel) >= 0 && TextObjects.Of(_caption)!.QuadVerts > 0;
            ++_presents;
        }

        internal bool Hit(int x, int y)
        {
            RequireActive();
            if (!_canHit || !_placed || _requested) return false;
            var target = CastPanel(_scene, _camera, x, y, out _, out _, _panel, _recording);
            return target == _cancel || target == _caption;
        }

        internal object Stats
        {
            get
            {
                RequireActive();
                TexId tex = ArtTexture();
                DbAnim.GetAnimation(_bar, "percentage", out float sample, out float length);
                Vector3 lo = SceneDb.HitObjBMin[_cancel.Index], hi = SceneDb.HitObjBMax[_cancel.Index];
                var rect = WindowInputs.PanelRect(_camera, SeamFrame.GuiScale);
                var origin = (lo - DbCamera.PosOf(_camera)) * (rect.Scale / Unit);
                var size = (hi - lo) * (rect.Scale / Unit);
                return new
                {
                    scene = _scene.Value, camera = _camera.Value, panel = _panel.Value,
                    model = SceneDb.ObjModel[_panel.Index]?.Name, art = _art, artReady = TexRegistry.Resident(tex),
                    texture = tex.Value, parts = _parts, compact = _compact, bar = _bar.Value,
                    barModel = SceneDb.ObjModel[_bar.Index]?.Name, engineStatus = _engineStatus, percent = _percent,
                    clip = DbAnim.CurrentAnimation(_bar), sample, length,
                    panelUp = LoadScreen.PanelUp, barMatched = LoadScreen.Bar() == Facade.ObjectShell(_bar),
                    issued = _issued, presents = _presents,
                    recordingVertices = _recording.IsNull ? 0 : TextObjects.Of(_recording)!.QuadVerts,
                    labels = _labels.Select((id, i) => new
                    {
                        tag = Tags[i], text = id.Value, vertices = TextObjects.Of(id)!.QuadVerts,
                        lines = TextObjects.Of(id)!.LineCount, visibleLines = TextObjects.Of(id)!.VisibleLines,
                        visible = SceneDb.ObjVisible[id.Index]
                    }).ToArray(),
                    cancel = new
                    {
                        button = _cancel.Value, model = SceneDb.ObjModel[_cancel.Index]?.Name,
                        clip = DbAnim.CurrentAnimation(_cancel), text = _caption.Value, vertices = TextObjects.Of(_caption)!.QuadVerts,
                        badgeVertices = TextObjects.Of(_badge)!.QuadVerts, ready = _canHit,
                        x = rect.X + origin.X, y = rect.Y + origin.Y, w = size.X, h = size.Y
                    }
                };
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            _requested = _canHit = false;
            if (_boundBar != 0)
            {
                if (LoadScreen.Bar() == _boundBar) LoadScreen.End();
                if (!RustHost.LoadBarStandalone(_boundBar, false))
                    throw new InvalidOperationException("Stale CX loading bar release.");
                _boundBar = 0;
            }
            foreach (DbId id in _labels)
                if (SceneDb.Objects.Valid(id)) TextObjects.Destroy(id);
            if (SceneDb.Objects.Valid(_recording)) TextObjects.Destroy(_recording);
            if (SceneDb.Objects.Valid(_badge)) TextObjects.Destroy(_badge);
            if (SceneDb.Objects.Valid(_caption)) TextObjects.Destroy(_caption);
            if (SceneDb.Objects.Valid(_cancel)) DestroyModelObject(_cancel);
            if (SceneDb.Objects.Valid(_bar)) DestroyModelObject(_bar);
            if (SceneDb.Objects.Valid(_panel)) DestroyModelObject(_panel);
            if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera);
            if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene);
        }
    }
}
