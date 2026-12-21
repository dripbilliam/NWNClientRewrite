using System.Numerics;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int LobbyServer = 1, LobbyPlayers = 2, LobbyRowBase = 2_000_000;
        private const string LobbyRowModel = "ctl_pre_btn_plyr";
        private const int LobbyRowChain = SheetRowChain - 1; // CharTab is one more ancestor than ButtonList.
        private readonly List<ChooserRow> _lobbyRows = new();
        private readonly SheetRail _lobbyRail = new();
        private DbId _lobbyPanel, _lobbyScene, _lobbyCamera, _lobbyText;
        private System.Drawing.Rectangle _lobbyClip;
        private Vector4 _lobbyBox;
        private int _lobbyPage, _lobbyCount, _lobbyTop, _lobbyStep;
        private bool _lobbyMeasured, _lobbyReady;

        // The character list stays mounted. Only the right-hand Pages child
        // and its clipped text or player rows are replaced on a new receipt.
        private void OpenLobbyPage(int page, string model)
        {
            RequireActive();
            if (!IsChooser || _requested) throw new InvalidOperationException("Invalid lobby page admission.");
            ReleaseRecord();
            ReleaseLobbyPage();
            _presents = _issued = 0;
            try
            {
                _lobbyPage = page;
                _lobbyPanel = PartyControl(model, _scene, _listPage, "Pages");
                (_lobbyScene, _lobbyCamera) = MapScene(page == LobbyServer ? model : LobbyRowModel);
            }
            catch { ReleaseLobbyPage(); throw; }
        }

        private void RequireLobbyPage(int page, bool complete = true)
        {
            RequireActive();
            if (!IsChooser || _requested || page != _lobbyPage || _recordPage >= 0 ||
                !SceneDb.Objects.Valid(_lobbyPanel) || SceneDb.ObjScene[_lobbyPanel.Index] != _scene ||
                SceneDb.ObjAttachTo[_lobbyPanel.Index] != _listPage ||
                !SceneDb.Scenes.Valid(_lobbyScene) || !SceneDb.Cameras.Valid(_lobbyCamera) ||
                SceneDb.CamScene[_lobbyCamera.Index] != _lobbyScene ||
                (page == LobbyServer
                    ? !SceneDb.Objects.Valid(_lobbyText) || SceneDb.ObjScene[_lobbyText.Index] != _lobbyScene ||
                      SceneDb.ObjAttachTo[_lobbyText.Index] != _lobbyPanel
                    : page != LobbyPlayers || complete && _lobbyCount != _lobbyRows.Count))
                throw new InvalidOperationException("Missing or stale character chooser lobby page.");
        }

        internal void SetLobbyInfo(string font, ReadOnlySpan<byte> payload)
        {
            if (font is not (TextFonts.Default or TextFonts.DialogLarge) || payload.Contains((byte)0))
                throw new InvalidDataException("Invalid character chooser server information.");
            OpenLobbyPage(LobbyServer, "pmod_details800");
            try
            {
                _lobbyText = TextObjects.Create(_lobbyScene, -1);
                _lobbyBox = AttachChooserDocument(_lobbyText, _lobbyPanel, font);
                SetChooserDocument(_lobbyText, payload, false);
                _lobbyStep = checked((int)MathF.Round(TextObjects.Of(_lobbyText)!.FontHeight));
                if (_lobbyStep <= 0) throw new InvalidDataException("Missing server information font metrics.");
                HitFeed.Fold();
            }
            catch { ReleaseLobbyPage(); throw; }
        }

        internal Vector4 LobbyInfoWindow(int top, float sizeTime)
        {
            RequireLobbyPage(LobbyServer);
            if (sizeTime != 0) throw new InvalidDataException("The server information panel has no rail.");
            _lobbyReady = false;
            Vector4 range = ScrollDocument(_lobbyText, TextObjects.Of(_lobbyText)!, top, _lobbyStep, (int)_lobbyBox.W);
            range.W = 0;
            _lobbyReady = true;
            return range;
        }

        internal void BeginLobbyPlayers(int count, int selected)
        {
            if (count < 0 || count > SceneDb.MaxObjects / 3 || selected != -1)
                throw new InvalidDataException("Invalid character chooser player count or selection.");
            OpenLobbyPage(LobbyPlayers, "ctl_pre_plyrlist");
            try
            {
                _lobbyCount = count;
                _ = JournalAnchor(_lobbyPanel, "listitem");
                _lobbyBox = ChooserViewport(_lobbyPanel);
                _lobbyStep = ChooserRowStep(LobbyRowModel);
                HitFeed.Fold();
            }
            catch { ReleaseLobbyPage(); throw; }
        }

        private void AddLobbyPlayer(int index, int flags, string name, string caption, string portrait)
        {
            RequireLobbyPage(LobbyPlayers, false);
            if (index != _lobbyRows.Count || index >= _lobbyCount || flags != 0)
                throw new InvalidDataException("Invalid or selectable lobby player row.");
            AddChooserControl(LobbyRowModel, _lobbyPanel, _lobbyScene, _lobbyRows, LobbyRowChain,
                false, name, caption, portrait);
        }

        internal Vector4 LobbyPlayersWindow(int top, float sizeTime)
        {
            RequireLobbyPage(LobbyPlayers);
            if (top < 0) throw new ArgumentOutOfRangeException(nameof(top));
            _lobbyReady = _lobbyMeasured = false;
            var range = ScrollChooserList(_lobbyPanel, _lobbyCamera, _lobbyRail, _lobbyCount, _lobbyStep, top, sizeTime, out _lobbyTop);
            _lobbyMeasured = true;
            return range;
        }

        internal void SetLobbyRail(float time, float offset, string up, string down)
        {
            RequireLobbyPage(LobbyPlayers);
            if (!_lobbyMeasured) throw new InvalidOperationException("Missing lobby player scroll measurement.");
            _lobbyRail.Set(time, offset, up, down);
            _lobbyReady = true;
        }

        private void PlaceLobbyPage(int x, int y, int page)
        {
            RequireLobbyPage(page);
            PositionChooserCamera(_lobbyCamera, _lobbyBox, x, y, page == LobbyPlayers);
            if (page == LobbyPlayers)
                PoseChooserRows(_lobbyRows, _lobbyPanel, _lobbyScene, LobbyRowChain, -1, -1, -1);
        }

        private void RequestLobbyView()
        {
            RequireLobbyPage(_chooserPage);
            if (!_lobbyReady) throw new InvalidOperationException("Missing character chooser lobby layout.");
            bool content = _lobbyPage == LobbyPlayers ? _lobbyRows.Count > 0 : TextQuads.Build(TextObjects.Of(_lobbyText)!);
            _lobbyClip = content ? SubmitChooserView(_lobbyScene, _lobbyCamera) : default;
        }

        private Vector4 LobbyBounds(int slot)
        {
            RequireLobbyPage(slot == 31 ? LobbyServer : LobbyPlayers);
            if (slot is 31 or 32) return _lobbyBox;
            if (slot is >= 80 and <= 85)
                return _lobbyRail.Bounds(_lobbyPanel, slot switch { 84 => 1, 85 => 0, _ => slot - 78 });
            int index = slot - LobbyRowBase;
            if (!_lobbyMeasured || (uint)index >= _lobbyRows.Count) throw new ArgumentOutOfRangeException(nameof(slot));
            int obj = _lobbyRows[index].Button.Index;
            Vector4 rect = SheetBox(SceneDb.HitObjBMin[obj], SceneDb.HitObjBMax[obj]);
            rect.Y -= _lobbyTop;
            return ClippedChooserRow(rect, _lobbyBox);
        }

        private int PickLobbyPage(int x, int y, DbId hit, int part)
        {
            RequireLobbyPage(_chooserPage);
            if (_lobbyPage == LobbyPlayers)
            {
                int rail = _lobbyRail.Pick(hit, part);
                if (rail >= 0) return rail == 0 ? 84 : 79 + rail;
            }
            if (_lobbyClip.Contains(x, y))
            {
                DbId obj = CastPanel(_lobbyScene, _lobbyCamera, x, y, out _);
                if (!obj.IsNull)
                {
                    if (obj == _lobbyText) return 31;
                    int index = _lobbyRows.FindIndex(row => obj == row.Button || obj == row.Name || obj == row.Caption);
                    if (index < 0) throw new InvalidOperationException("Unowned lobby page hit.");
                    return LobbyRowBase + index;
                }
            }
            return hit == _lobbyPanel ? (_lobbyPage == LobbyServer ? 31 : 32) : -1;
        }

        private object? LobbyServerStats()
        {
            if (_lobbyPage != LobbyServer) return null;
            TextDoc doc = TextObjects.Of(_lobbyText)!;
            Vector4 metrics = DocumentMetrics(doc, _lobbyStep, (int)_lobbyBox.W);
            return new
            {
                panel = _lobbyPanel.Value, model = SceneDb.ObjModel[_lobbyPanel.Index]?.Name,
                parent = SceneDb.ObjAttachTo[_lobbyPanel.Index].Value, text = _lobbyText.Value,
                scene = _lobbyScene.Value, camera = _lobbyCamera.Value, font = doc.Font?.Name,
                lines = doc.LineCount, vertices = doc.QuadVerts, inputBytes = EditSelect.Joined(doc).Length,
                total = metrics.X, top = metrics.Y, step = metrics.Z, viewport = metrics.W, clipped = !_lobbyClip.IsEmpty
            };
        }

        private object? LobbyPlayersStats() => _lobbyPage != LobbyPlayers ? null : new
        {
            list = _lobbyPanel.Value, model = SceneDb.ObjModel[_lobbyPanel.Index]?.Name,
            parent = SceneDb.ObjAttachTo[_lobbyPanel.Index].Value, scene = _lobbyScene.Value, camera = _lobbyCamera.Value,
            count = _lobbyCount, top = _lobbyTop, step = _lobbyStep, total = _lobbyCount * _lobbyStep,
            viewport = MathF.Round(_lobbyBox.W), clipped = !_lobbyClip.IsEmpty, rail = _lobbyRail.Stats,
            rows = _lobbyRows.Select(ChooserRowStats).ToArray()
        };

        private void ReleaseLobbyPage()
        {
            _lobbyRail.Release();
            for (int i = _lobbyRows.Count - 1; i >= 0; --i) _lobbyRows[i].Release();
            _lobbyRows.Clear();
            if (SceneDb.Objects.Valid(_lobbyText)) TextObjects.Destroy(_lobbyText);
            if (SceneDb.Cameras.Valid(_lobbyCamera)) DestroySceneCamera(_lobbyCamera);
            if (SceneDb.Scenes.Valid(_lobbyScene)) DestroyScene(_lobbyScene);
            if (SceneDb.Objects.Valid(_lobbyPanel)) DestroyModelObject(_lobbyPanel);
            _lobbyText = _lobbyCamera = _lobbyScene = _lobbyPanel = default;
            _lobbyBox = default;
            _lobbyClip = default;
            _lobbyCount = _lobbyPage = _lobbyStep = _lobbyTop = 0;
            _lobbyMeasured = _lobbyReady = false;
        }
    }
}
