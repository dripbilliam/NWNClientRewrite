using System;
using System.IO;
using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.MdlCheck;

namespace NWNAnalog.AlloyHost;

/// <summary>Owns one installed placeable, its Alloy world scene and a bounds-framed camera.
/// The host owns the frame loop, including the dirty fold following disposal.</summary>
internal sealed class InstalledScene : IDisposable, IResourceSource
{
    internal KeyBif Resources { get; }

    // The standalone probe takes an explicit archive. The client never creates this scene.
    byte[]? IResourceSource.Read(string name, ushort type) => Resources.Read(name, type);
    ushort IResourceSource.RasterType(string name)
    {
        var key = name.ToLowerInvariant();
        if (Resources.Resources.Contains((key, (ushort)2033))) return 2033;
        return Resources.Resources.Contains((key, (ushort)3)) ? (ushort)3 : (ushort)0;
    }
    internal ModelDef Model { get; }
    internal DbId Scene { get; }
    internal DbId Camera { get; }
    internal DbId ObjectId { get; }

    private readonly DbId _cameraObject;
    private bool _disposed;
    private readonly Func<string, byte[]?>? _previousMaterial = MtrDef.Bytes;
    private readonly Func<string, int>? _previousHint = MdlParser.MaterialHint;

    internal InstalledScene(string keyPath, string resref)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(resref);
        Resources = new KeyBif(keyPath);
        try
        {
            MtrDef.Forget();
            MtrDef.Bytes = material =>
            {
                lock (Resources) return Resources.Read(material.ToLowerInvariant(), MtrFeed.MtrResType);
            };
            MdlParser.MaterialHint = static name => MtrDef.Resolve(name)?.RenderHint ?? 0;
            const ushort mdl = 2002;
            string name = resref.ToLowerInvariant();
            byte[] data = Resources.Read(name, mdl)
                ?? throw new FileNotFoundException($"Cannot read {name}.mdl from {keyPath}.");
            Model = MdlParser.Parse(data, name, out string? error)
                ?? throw new InvalidDataException($"Cannot parse {name}.mdl. {error}");
            if (Model.Refusals != 0)
                throw new InvalidDataException($"Alloy rejected parts of {name}.mdl. {Model.RefusalNote}");

            Scene = DbScene.Create("sceneWorldNWNAnalog");
            if (Scene.IsNull) throw new InvalidOperationException("Alloy scene allocation failed.");
            SceneDb.SceneIsWorld[Scene.Index] = true;
            SceneDb.SceneAmbient[Scene.Index] = new Vector3(.26f);

            ObjectId = SceneDb.Objects.Alloc();
            if (ObjectId.IsNull) throw new InvalidOperationException("Alloy model allocation failed.");
            int o = ObjectId.Index;
            DbFeed.InitObject(o);
            SceneDb.ObjKindOf[o] = ObjKind.Model;
            SceneDb.ObjModel[o] = Model;
            SceneDb.ObjPos[o] = Vector3.Zero;
            SceneDb.ObjRot[o] = Quaternion.Identity;
            SceneDb.ObjScale[o] = 1f;
            SceneDb.ObjFlags[o] = ObjFlag.Static;
            DbScene.JoinNew(Scene, ObjectId);
            if (!PartTree.Build(ObjectId, Model))
                throw new InvalidOperationException($"Alloy could not build the part tree for {name}.");
            DbAnim.ObjectCreated(ObjectId);
            DbAnim.ComposeFor(ObjectId);

            _cameraObject = SceneDb.Objects.Alloc();
            if (_cameraObject.IsNull) throw new InvalidOperationException("Alloy camera object allocation failed.");
            int c = _cameraObject.Index;
            DbFeed.InitObject(c);
            SceneDb.ObjKindOf[c] = ObjKind.Empty;
            SceneDb.ObjModel[c] = null;
            SceneDb.ObjScale[c] = 1f;
            DbAnim.ObjectCreated(_cameraObject);
            Camera = DbCamera.Create(_cameraObject);
            if (Camera.IsNull) throw new InvalidOperationException("Alloy camera allocation failed.");
            DbCamera.AttachToScene(Camera, Scene);

            FrameCamera();
        }
        catch
        {
            Dispose();
            throw;
        }
    }

    private static MeshDef? VisibleMesh(int p)
    {
        if (!SceneDb.PartEnabled[p] || SceneDb.PartMerged[p] || SceneDb.PartAlpha[p] <= 0f ||
            SceneDb.PartFade[p] <= 0f || SceneDb.LodHidden(SceneDb.PartLodTree[p], SceneDb.ObjLodShown[SceneDb.PartObj[p].Index]) ||
            SceneDb.PartMeshDef[p] is not { Render: true, Indices.Length: >= 3 } mesh ||
            DrawRecipe.TwinShadowed(SceneDb.PartModel[p]!, SceneDb.PartNode[p])) return null;
        return mesh;
    }

    private void FrameCamera()
    {
        // Model bounds can include a light's entire range. Fit only indexed surface
        // vertices in the composed rest pose, looking down camera -Z with NWN Z-up.
        const float fov = 40f, aspect = 16f / 9f, fill = .82f;
        Matrix4x4 pose = Matrix4x4.CreateWorld(Vector3.Zero, new Vector3(-.55f, -2, -.35f), Vector3.UnitZ);
        Matrix4x4 toCamera = Matrix4x4.Transpose(pose);
        Vector2 slope = new Vector2(aspect, 1f) * (fill * MathF.Tan(fov * MathF.PI / 360f));
        Vector2 lo = new(float.PositiveInfinity), hi = new(float.NegativeInfinity);
        float minZ = float.PositiveInfinity, maxZ = float.NegativeInfinity;
        int first = SceneDb.ObjPartFirst[ObjectId.Index], count = SceneDb.ObjPartCount[ObjectId.Index];
        for (int p = first; p < first + count; p++)
        {
            if (VisibleMesh(p) is not { } mesh) continue;
            Matrix4x4 transform = SceneDb.PartWorld[p] * toCamera;
            foreach (uint index in mesh.Indices)
            {
                Vector3 v = Vector3.Transform(mesh.Positions[index], transform);
                Vector2 xy = new(v.X, v.Y);
                // At eye depth d each vertex needs |xy - center| <= slope * (d - z).
                // The two extrema per axis give both the center and closest fitting d.
                lo = Vector2.Min(lo, xy - slope * v.Z);
                hi = Vector2.Max(hi, xy + slope * v.Z);
                minZ = MathF.Min(minZ, v.Z);
                maxZ = MathF.Max(maxZ, v.Z);
            }
        }
        Vector2 center = (lo + hi) * .5f;
        Vector2 need = (hi - lo) * .5f / slope;
        float depth = MathF.Max(MathF.Max(need.X, need.Y), maxZ + .05f * (maxZ - minZ));
        if (!(depth > maxZ) || !float.IsFinite(depth - minZ))
            throw new InvalidDataException($"No renderable bounds for {Model.Name}.mdl.");
        SceneDb.SceneFocus[Scene.Index] = Vector3.Transform(new Vector3(center, (minZ + maxZ) * .5f), pose);
        DbCamera.SetPosition(Camera, Vector3.Transform(new Vector3(center, depth), pose));
        DbCamera.SetOrientation(Camera, Quaternion.CreateFromRotationMatrix(pose));
        DbCamera.SetViewAngle(Camera, fov);
        DbCamera.SetClipDist(Camera, (depth - maxZ) * .5f, (depth - minZ) * 1.5f);
        DbAnim.ComposeFor(_cameraObject);
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        EmitterSim.HostReset();
        try
        {
            if (!_cameraObject.IsNull && SceneDb.Objects.Valid(_cameraObject))
            {
                DbAnim.ObjectRetired(_cameraObject);
                if (Camera.IsNull) SceneDb.Objects.Free(_cameraObject);
            }
            if (!Camera.IsNull) DbCamera.Destroy(Camera);
            if (!ObjectId.IsNull && SceneDb.Objects.Valid(ObjectId))
            {
                DbScene.Leave(Scene, ObjectId);
                DbAnim.ObjectRetired(ObjectId);
                PartTree.Free(ObjectId);
                SceneDb.ObjModel[ObjectId.Index] = null;
                SceneDb.Objects.Free(ObjectId);
            }
            if (!Scene.IsNull && SceneDb.Scenes.Valid(Scene))
            {
                DrawRecipe.Forget(Model);
                // Destroy the local preview without revoking global area resources.
                SceneDb.SceneIsWorld[Scene.Index] = false;
                // Release our empty list. A nonempty list still needs Alloy's object
                // bridge to detach its members, and must retain that diagnostic.
                if (SceneDb.SceneObjects[Scene.Index] is { Count: 0 })
                    SceneDb.SceneObjects[Scene.Index] = null;
                DbScene.Destroy(Scene);
            }
        }
        finally
        {
            MdlParser.MaterialHint = _previousHint;
            MtrDef.Bytes = _previousMaterial;
            MtrDef.Forget();
            Resources.Dispose();
        }
    }

    internal static string Check(string keyPath, string resref)
    {
        static bool Empty() => SceneDb.Scenes.Live == 0 && SceneDb.Cameras.Live == 0 &&
            SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 && DbFeed.Retrying == 0 &&
            DbGrid.Filed == 0 && DbGrid.Unboxed == 0 && DbGrid.Movers == 0;

        if (!Empty()) throw new InvalidOperationException("Installed model check requires an empty scene database.");
        int initialSlots = AlloyRenderer.DbTableSnapshot().OwnLive;
        int nodes, visible, indices = 0;
        try
        {
            using var world = new InstalledScene(keyPath, resref);
            TexRegistry.Attach(new CX.Framework.ExtenderLog());
            TexRegistry.StartPreview(world, draw: false);
            nodes = world.Model.Nodes.Length;
            if (DbFeed.TakeFrame() == 0 || DbFeed.Retrying != 0)
                throw new InvalidOperationException($"Alloy did not stage all geometry for {resref}.");
            if (!DbCamera.BuildView(world.Camera, 0, 0, 640, 360, 640, 360, default, out var view)
                || !view.Valid || !view.Perspective)
                throw new InvalidOperationException("Alloy could not build a perspective view.");
            Span<CullPlane> planes = stackalloc CullPlane[6];
            CullPass.Planes(view.View * view.Proj, planes, DbCamera.PosOf(world.Camera));
            foreach (var plane in planes)
                if (!(plane.SignedDistance(SceneDb.SceneFocus[world.Scene.Index]) > 0f))
                    throw new InvalidOperationException("Model center lies outside the camera frustum.");
            visible = DbFeed.Visible(world.Scene, planes, 0);
            if (visible == 0) throw new InvalidOperationException($"No visible draw slots for {resref}.");
            float coverage = 0f;
            for (int i = 0; i < visible; i++)
            {
                int slot = DbFeed.VisibleSlot(i);
                if (!AlloyRenderer.DbSlot(slot)) throw new InvalidOperationException($"Invalid draw slot {slot}.");
                int p = AlloyRenderer._oDbPart[slot], recipe = SceneDb.PartRecipe[p];
                if (SceneDb.PartObj[p] != world.ObjectId || SceneDb.PartSlot[p] != slot ||
                    AlloyRenderer._dData[slot].Model != SceneDb.PartWorld[p] || recipe < 0 ||
                    !MeshArenaDraw.Draw(DrawRecipe.Range(recipe), 0, out int count, out _, out _) ||
                    count <= 0 || count % 3 != 0)
                    throw new InvalidOperationException($"Invalid staged geometry or transform in slot {slot}.");
                indices = checked(indices + count);
                if (VisibleMesh(p) is not { } mesh) continue;
                Matrix4x4 clip = AlloyRenderer._dData[slot].Model * view.View * view.Proj;
                foreach (uint index in mesh.Indices)
                {
                    Vector4 v = Vector4.Transform(new Vector4(mesh.Positions[index], 1), clip);
                    if (!(v.W > 0 && MathF.Abs(v.Z) < v.W))
                        throw new InvalidOperationException($"Camera clips {resref} at slot {slot}.");
                    coverage = MathF.Max(coverage, MathF.Max(MathF.Abs(v.X), MathF.Abs(v.Y)) / v.W);
                }
            }
            if (!(coverage > .75f && coverage < .9f))
                throw new InvalidOperationException($"Unexpected projected extent for {resref} ({coverage:P1}).");
            if (DbFeed.TakeFrame() != 0)
                throw new InvalidOperationException("Alloy rewrote records on an unchanged frame.");
        }
        finally
        {
            try
            {
                DbFeed.TakeFrame();
                SceneDb.Cameras.TakeDirty();
                SceneDb.Scenes.TakeDirty();
            }
            finally { TexRegistry.EndPreview(); }
        }
        if (!Empty() || AlloyRenderer.DbTableSnapshot().OwnLive != initialSlots)
            throw new InvalidOperationException("Alloy retained scene records after disposal.");
        return $"Alloy installed {resref}.mdl | {nodes} nodes | {visible} visible draws | {indices} indices | idle writes=0 | released";
    }
}
