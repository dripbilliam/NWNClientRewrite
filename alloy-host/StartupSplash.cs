using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // CPregameIntro supplies the fade. LOAD_LEGAL is one authored model,
    // including the texture assignments on its individual planes.
    internal sealed class StartupSplash : IDisposable
    {
        private const string Model = "load_legal";
        private readonly SessionCatalog _source;
        private readonly Vector4 _extent;
        private readonly DbId _scene, _camera, _panel;
        private int _width, _height, _presents, _issued;
        private bool _requested, _disposed;

        internal StartupSplash(SessionCatalog source)
        {
            ArgumentNullException.ThrowIfNull(source);
            _source = source;
            RequireSource();
            try
            {
                (_scene, _camera) = MapScene("LOAD_LEGAL");
                _panel = PartyControl(Model, _scene);
                RequireActive();
                HitFeed.Fold();
                _extent = SheetBox(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMax[_panel.Index]);
            }
            catch { Dispose(); throw; }
        }

        private void RequireSource()
        {
            ObjectDisposedException.ThrowIf(_disposed, this);
            if (!GuiPass.Capturing || !ReferenceEquals(TexRegistry.SessionSource, _source) ||
                !ReferenceEquals(ModelCache.Source, _source))
                throw new InvalidOperationException("Missing startup splash catalog or CX GUI pass.");
        }

        private void RequireActive()
        {
            RequireSource();
            if (!SceneDb.Scenes.Valid(_scene) || !SceneDb.Cameras.Valid(_camera) ||
                SceneDb.CamScene[_camera.Index] != _scene || !SceneDb.Objects.Valid(_panel) ||
                SceneDb.ObjScene[_panel.Index] != _scene || !SceneDb.ObjAttachTo[_panel.Index].IsNull ||
                Facade.ObjectShell(_panel) == 0 || SceneDb.ObjModel[_panel.Index] is not { } model ||
                !ReferenceEquals(ModelCache.FindModel(Model), model) || ModelCache.RefsOf(model) <= 0)
                throw new InvalidOperationException("Stale CX startup splash.");
        }

        // The first CX feed interns the recipes even when the shell is still
        // transparent. The model owns their textures for the entire splash.
        private bool CheckArt(out int count)
        {
            RequireActive();
            count = 0;
            if (_presents == 0) return false;
            var textures = new HashSet<TexId>();
            bool ready = true;
            int first = SceneDb.ObjPartFirst[_panel.Index];
            int end = first + SceneDb.ObjPartCount[_panel.Index];
            for (int p = first; p < end; ++p)
            {
                if (!SceneDb.PartEnabled[p] || SceneDb.PartMerged[p] || SceneDb.PartMeshDef[p] == null) continue;
                int recipe = SceneDb.PartRecipe[p];
                if (recipe < 0) throw new InvalidDataException("Missing LOAD_LEGAL mesh recipe.");
                string name = DrawRecipe.TexName(recipe, 0);
                if (name.Length == 0) continue;
                TexId texture = SceneDb.PartTex(p, recipe, 0);
                var state = TexRegistry.StateOf(texture);
                if (TexRegistry.Final(texture) || state is TexState.Free or TexState.Idle ||
                    !TexRegistry.ResrefOf(texture).Equals(name, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Unavailable LOAD_LEGAL bitmap {name} ({state}).");
                textures.Add(texture);
                ready &= TexRegistry.Resident(texture);
            }
            count = textures.Count;
            if (count == 0) throw new InvalidDataException("Missing LOAD_LEGAL textures.");
            return ready;
        }

        internal bool Ready => CheckArt(out _);

        internal void RequestView(float alpha)
        {
            RequireActive();
            if (_requested || !float.IsFinite(alpha) || alpha is < 0 or > 1)
                throw new InvalidOperationException("Invalid startup splash request.");
            var (width, height) = WindowInputs.PanelViewport();
            if (width <= 0 || height <= 0) throw new InvalidOperationException("Missing startup splash viewport.");
            if (width != _width || height != _height)
            {
                int artWidth = checked((int)MathF.Round(_extent.Z)), artHeight = checked((int)MathF.Round(_extent.W));
                if (artWidth <= 0 || artHeight <= 0) throw new InvalidDataException("Invalid LOAD_LEGAL extent.");
                var fit = MoviePlate.Fit(artWidth, artHeight, width, height);
                float scale = fit.Sx * width / _extent.Z;
                if (ObjectSlots.ApplyScale(_panel, Facade.ObjectShell(_panel), scale, 0) == 0)
                    throw new InvalidOperationException("CX refused LOAD_LEGAL scale.");
                DbAnim.ComposeFor(_panel);
                const float unit = TextObjects.UnitPerPixel;
                DbCamera.SetViewPort(_camera, 0, 0, width, height);
                DbCamera.SetPosition(_camera, new(
                    ((_extent.X + _extent.Z * .5f) * scale - width * .5f) * unit,
                    ((-_extent.Y - _extent.W * .5f) * scale - height * .5f) * unit, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[_camera.Index]);
                _width = width;
                _height = height;
            }
            TintMap(_panel, alpha);
            RequestGuiView(_scene, _camera);
            _requested = true;
        }

        internal void Presented()
        {
            RequireActive();
            if (!_requested || DbGui.LastWhy is not ('C' or 'd'))
                throw new InvalidOperationException($"CX refused the startup splash. {DbGui.Stats()}");
            _requested = false;
            _issued = DbGui.LastIssued;
            ++_presents;
            if (Ready && SceneDb.ObjTint[_panel.Index].W > 0 && _issued <= 0)
                throw new InvalidOperationException($"CX issued no LOAD_LEGAL geometry. {DbGui.Stats()}");
        }

        internal object Stats
        {
            get
            {
                bool ready = CheckArt(out int textures);
                return new
                {
                    scene = _scene.Value, camera = _camera.Value, panel = _panel.Value,
                    model = SceneDb.ObjModel[_panel.Index]!.Name, issued = _issued, presents = _presents,
                    alpha = SceneDb.ObjTint[_panel.Index].W, ready, textures
                };
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            _disposed = true;
            if (SceneDb.Objects.Valid(_panel)) DestroyModelObject(_panel);
            if (SceneDb.Cameras.Valid(_camera)) DestroySceneCamera(_camera);
            if (SceneDb.Scenes.Valid(_scene)) DestroyScene(_scene);
        }
    }
}
