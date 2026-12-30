using System;
using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal static class SceneProbe
{
    private static unsafe void CheckParticleRecords()
    {
        CX.Framework.EngineLayout.RequireParticleLayout();
        int bytes = CX.Framework.EngineLayout.ParticleStride;
        Span<byte> arena = stackalloc byte[3 * bytes];
        arena.Fill(0x5a);
        fixed (byte* first = arena)
        {
            var middle = new CX.Engine.Particle((nint)(first + bytes));
            middle.Pos = Vector3.UnitY;
            middle.PrevPos = Vector3.UnitX;
            middle.Vel = Vector3.UnitZ;
            middle.Age = 0.75f;
            middle.Frame = 41;
            if (middle.Pos != Vector3.UnitY || middle.PrevPos != Vector3.UnitX || middle.Vel != Vector3.UnitZ ||
                middle.Age != 0.75f || middle.Frame != 41 || arena[..bytes].ContainsAnyExcept((byte)0x5a) ||
                arena[(bytes * 2)..].ContainsAnyExcept((byte)0x5a))
                throw new InvalidOperationException("The Alloy particle record overlaps an adjacent slot.");
        }
    }

    private static void RejectDyeRows(DbId obj, ReadOnlySpan<int> rows)
    {
        try { LiveArea.SetDyeRows(obj, rows); }
        catch (InvalidDataException) { return; }
        throw new InvalidOperationException("Alloy admitted invalid palette rows or a retired owner.");
    }

    private static void CheckDyeRows(DbId obj)
    {
        ReadOnlySpan<int> rows = [0, 511, 700, 1005, 1210, 1110, 1409, 1481, 1661, 1791];
        long before = PltColors.ColourWrites;
        LiveArea.SetDyeRows(obj, rows);
        LiveArea.SetDyeRows(obj, rows);
        RejectDyeRows(obj, rows[..9]);
        RejectDyeRows(obj, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
        RejectDyeRows(obj, [1, 2, 3, 4, 5, 6, 7, 8, 9, -1]);
        RejectDyeRows(obj, [1, 2, 3, 4, 5, 6, 7, 8, 9, 1792]);
        if (PltColors.ColourWrites != before + 1)
            throw new InvalidOperationException("Repeated or invalid palette rows dirtied the object.");
        for (int i = 0; i < rows.Length; ++i)
            if (PltColors.Row(obj, i) != rows[i])
                throw new InvalidOperationException($"CX changed absolute palette row {i}.");
    }

    private static void CheckCameraRuntime(DbId camera)
    {
        // The CPU scene has no dissolve candidates.
        DbKeyhole.Write(SceneDb.CamFacade[camera.Index], Array.Empty<int>(), 0, Array.Empty<int>(), camera);
        WorldShaderInputs.VerifyHostCamera(camera);
    }

    private static ModelDef ProbeModel()
    {
        var mesh = new MeshDef
        {
            Positions = [new(-.5f, -.5f, 0), new(.5f, -.5f, 0), new(.5f, .5f, 0), new(-.5f, .5f, 0)],
            Normals = [Vector3.UnitZ, Vector3.UnitZ, Vector3.UnitZ, Vector3.UnitZ],
            Indices = [0, 1, 2, 0, 2, 3],
            BMin = new(-.5f, -.5f, 0), BMax = new(.5f, .5f, 0), Radius = MathF.Sqrt(.5f),
        };
        mesh.Uv[0] = [Vector2.Zero, Vector2.UnitX, Vector2.One, Vector2.UnitY];
        var model = new ModelDef
        {
            Anims = [new AnimDef
            {
                Name = "probe", Length = .5f, AnimRoot = "root",
                Nodes = [new AnimNode { Name = "root", Parent = -1 },
                         new AnimNode { Name = "quad", Parent = 0, Controllers = [
                            new ControllerTrack { Type = Ctl.Position, Columns = 3, Times = [0f, .5f],
                                Values = [0f, 0f, 0f, 1f, 0f, 0f] }] }]
            }, new AnimDef
            {
                Name = "strike", Length = .5f, AnimRoot = "root",
                Nodes = [new AnimNode { Name = "root", Parent = -1 },
                         new AnimNode { Name = "quad", Parent = 0, Controllers = [
                            new ControllerTrack { Type = Ctl.Position, Columns = 3, Times = [0f, .5f],
                                Values = [0f, 0f, 0f, 0f, 1f, 0f] }] }]
            }],
            Name = "nwa_probe", BMin = mesh.BMin, BMax = mesh.BMax, Radius = mesh.Radius,
            Nodes =
            [
                new() { Name = "root", Index = 0, Parent = -1, Kind = NodeKind.Dummy, Children = [1] },
                new() { Name = "quad", Index = 1, Parent = 0, Kind = NodeKind.TriMesh, Mesh = mesh },
            ],
        };
        model.NodeByName["root"] = 0;
        model.NodeByName["quad"] = 1;
        return model;
    }

    // The catalog probe transfers one reference to the real worker request.
    // Each actor sharing the model must own its own CX override reference.
    internal static void CheckCatalogItemPalette(TexId held)
    {
        static void Build(ModelDef model, ref DbId obj)
        {
            obj = SceneDb.Objects.Alloc();
            if (obj.IsNull) throw new InvalidOperationException("No item probe object.");
            DbFeed.InitObject(obj.Index);
            SceneDb.ObjKindOf[obj.Index] = ObjKind.Model;
            SceneDb.ObjModel[obj.Index] = model;
            if (!PartTree.Build(obj, model) || SceneDb.ObjPartCount[obj.Index] != 2)
                throw new InvalidOperationException("Missing item probe part tree.");
        }
        static void Retire(ref DbId obj)
        {
            if (obj.IsNull) return;
            CX.Alloy.Seam.ObjectTex.Free(obj);
            PltColors.Free(obj);
            PartTree.Free(obj);
            SceneDb.ObjModel[obj.Index] = null;
            SceneDb.Objects.Free(obj);
            obj = default;
        }
        static int Diffuse(DbId obj)
            => SceneDb.PartTexId[(SceneDb.ObjPartFirst[obj.Index] + 1) * CX.Alloy.Seam.PartSlots.Slots];

        const string name = "nwa_pltprobe";
        DbId a = default, b = default;
        var model = ProbeModel();
        try
        {
            Build(model, ref a);
            CheckItemPalette(a, model.Nodes[1].Mesh!, held);
            CheckStagedPalette(a, SceneDb.ObjPartFirst[a.Index] + 1);
            // The registry key excludes kind. An existing PLT must not satisfy
            // a plain override just because its resref matches.
            try
            {
                LiveArea.ApplyBitmap(a, name, isPlt: false);
                throw new InvalidOperationException("A plain override accepted a shared PLT.");
            }
            catch (InvalidDataException) when (Diffuse(a) == (int)held.Value) { }
            CX.Alloy.Seam.ObjectTex.Free(a);

            Build(model, ref b);
            LiveArea.ApplyBitmap(a, name, isPlt: true);
            LiveArea.ApplyBitmap(b, name, isPlt: true);
            TexId shared = held;
            if (Diffuse(a) != (int)shared.Value || Diffuse(b) != (int)shared.Value)
                throw new InvalidOperationException("Shared actors did not bind the same CX palette.");
            TexRegistry.Release(held);
            held = default;
            Retire(ref a);
            if (Diffuse(b) != (int)shared.Value || TexRegistry.Forget(name) ||
                TexRegistry.StateOf(shared) != TexState.Loading)
                throw new InvalidOperationException("Retiring one actor lost another actor's palette.");
            Retire(ref b);
            if (TexRegistry.StateOf(shared) != TexState.Idle)
                throw new InvalidOperationException("The final actor left an extra palette reference.");
        }
        finally
        {
            if (!held.IsNull) TexRegistry.Release(held);
            PltColors.Clear(0);
            Retire(ref b);
            Retire(ref a);
            DrawRecipe.Forget(model);
        }
    }

    // The headless catalog has two contrasting rows per bank. Verify CX's
    // actual draw-record words and Rust pixel resolve, including the second
    // metal on body versus item and an unfilled (still addressable) row.
    private static void CheckStagedPalette(DbId obj, int part)
    {
        Span<int> selected = [0, 257, 513, 512, 1025, 1024, 1281, 1280, 1536, 1791];
        Span<ushort> staged = stackalloc ushort[PltColors.Layers];
        ReadOnlySpan<uint> colors = [
            0x801e0001, 0xff1e0100, 0xff1e0200, 0x801e0201, 0xff1e0400,
            0x801e0401, 0xff1e0500, 0x801e0501, 0x801e0601, 0
        ];
        for (int kind = 0; kind < 2; ++kind)
        {
            if (kind == 1) selected[3] = 768;
            LiveArea.SetDyeRows(obj, selected);
            PltColors.Stage(0, obj, part);
            if (!PltColors.Flagged(0)) throw new InvalidDataException("Missing PLT draw flag.");
            for (int layer = 0; layer < staged.Length; ++layer)
            {
                uint word = PltColors.WordAt(0, layer / 2);
                staged[layer] = (ushort)(word >> (16 * (layer % 2)));
            }
            for (byte layer = 0; layer < staged.Length; ++layer)
            {
                uint expected = kind == 1 && layer == 3 ? 0x801e0301u : colors[layer];
                if (staged[layer] != selected[layer] || PltImage.Resolve(PltPalettes.Master, staged, 30, layer) != expected)
                    throw new InvalidDataException($"CX staged the wrong palette color at layer {layer} in scheme {kind}.");
            }
        }
    }

    private static void CheckItemPalette(DbId obj, MeshDef mesh, TexId held)
    {
        static void Reject(DbId owner)
        {
            try { LiveArea.ItemPaletteSlots(owner, "nwa_pltprobe"); }
            catch (InvalidDataException) { return; }
            throw new InvalidOperationException("Alloy accepted an invalid item part range or owner.");
        }
        static void Expect(bool ok, string rule)
        {
            if (!ok) throw new InvalidOperationException($"Alloy item palette failed at {rule}.");
        }

        int o = obj.Index, root = SceneDb.ObjPartFirst[o], quad = root + 1;
        int diffuse = quad * CX.Alloy.Seam.PartSlots.Slots;
        Reject(default);
        SceneDb.ObjPartFirst[o] = SceneDb.MaxParts - 1;
        Reject(obj);
        SceneDb.ObjPartFirst[o] = root;
        SceneDb.ObjPartCount[o] = -1;
        Reject(obj);
        SceneDb.ObjPartCount[o] = 2;
        SceneDb.PartObj[quad] = default;
        Reject(obj);
        SceneDb.PartObj[quad] = obj;

        const string name = "nwa_pltprobe";
        Expect(LiveArea.ItemPaletteSlots(obj, name) == 1 && SceneDb.PartTexId[diffuse] == (int)held.Value,
               "empty diffuse");
        ActorProgramTextures.Restore(obj, "", false);
        Expect(SceneDb.PartTexId[diffuse] == 0, "CX cleared the item override");
        ActorProgramTextures.Restore(obj, "", false, name);
        Expect(SceneDb.PartTexId[diffuse] == (int)held.Value, "restored admitted item palette");
        CX.Alloy.Seam.ObjectTex.Free(obj);
        mesh.Textures[0] = "authored";
        Expect(LiveArea.ItemPaletteSlots(obj, name) == 0 && SceneDb.PartTexId[diffuse] == 0,
               "authored-only item");
        mesh.Textures[0] = "";
        mesh.MaterialName = "authored";
        Expect(LiveArea.ItemPaletteSlots(obj, name) == 0, "authored material");
        mesh.MaterialName = "";
        SceneDb.PartMtrOverride[quad] = true;
        Expect(LiveArea.ItemPaletteSlots(obj, name) == 0, "material override");
        SceneDb.PartMtrOverride[quad] = false;
        mesh.Render = false;
        Expect(LiveArea.ItemPaletteSlots(obj, name) == 0, "disabled mesh");
        mesh.Render = true;
        (mesh.Uv[0], mesh.Uv[1]) = (mesh.Uv[1], mesh.Uv[0]);
        Expect(LiveArea.ItemPaletteSlots(obj, name) == 0, "secondary UVs only");
        (mesh.Uv[0], mesh.Uv[1]) = (mesh.Uv[1], mesh.Uv[0]);

        // Two eligible parts acquire independently and leave slot one alone.
        int first = root * CX.Alloy.Seam.PartSlots.Slots;
        SceneDb.PartMeshDef[root] = mesh;
        mesh.Textures[1] = "authored";
        try
        {
            Expect(LiveArea.ItemPaletteSlots(obj, name) == 2 &&
                   SceneDb.PartTexId[first] == (int)held.Value && SceneDb.PartTexId[diffuse] == (int)held.Value &&
                   SceneDb.PartTexId[first + 1] == 0 && SceneDb.PartTexId[diffuse + 1] == 0 &&
                   mesh.Textures[0] == "" && mesh.Textures[1] == "authored", "all eligible diffuse slots");
            Expect(LiveArea.ItemPaletteSlots(obj, "unused") == 0, "occupied diffuse slots");
        }
        finally
        {
            CX.Alloy.Seam.ObjectTex.Free(obj);
            SceneDb.PartMeshDef[root] = null;
            mesh.Textures[1] = "";
        }
        Expect(SceneDb.PartTexId[first] == 0 && SceneDb.PartTexId[diffuse] == 0,
               "part texture ownership release");
    }

    private static void CheckPlayback(DbId scene, DbId root)
    {
        foreach (float speed in new[] { 1f, -1f })
        {
            foreach (bool loop in new[] { false, true })
            {
                int flags = (loop ? 0 : RunFlags.FadeOut) | RunFlags.NoFadeIn;
                LiveArea.PlayClip(root, "probe", speed, flags, 0);
                DbAnim.Animate(scene, .1f);
                if (DbAnim.CurrentAnimation(root) != "probe")
                    throw new InvalidOperationException("Actor animation never started.");
                for (int n = 0; n < 7; n++) DbAnim.Animate(scene, .1f);
                if ((DbAnim.CurrentAnimation(root) == "probe") != loop)
                    throw new InvalidOperationException($"Incorrect actor lifetime at rate {speed} flags {flags}.");
                LiveArea.PlayClip(root, "", speed, 0, 0);
                if (DbAnim.CurrentAnimation(root) != null)
                    throw new InvalidOperationException("Actor animation did not stop.");
            }
        }
    }

    // Exercise a stationary root and an attached piece through CX's actual
    // material and transform paths. Never alter a live character for a test.
    private static void CheckActorVisuals(DbId scene, DbId root, ModelDef model, int anchor, int quad)
    {
        int r = root.Index;
        Vector3 position = SceneDb.ObjPos[r];
        float partAlpha = SceneDb.PartAlpha[quad], partFade = SceneDb.PartFade[quad];
        DbId piece = SceneDb.Objects.Alloc();
        if (piece.IsNull) throw new InvalidOperationException("No slot for the Alloy actor probe.");
        int c = piece.Index;
        DbFeed.InitObject(c);
        SceneDb.ObjKindOf[c] = ObjKind.Model;
        // CX applies the parent pose to matching graft joints. Give the item
        // a distinct moving joint so a shared node cannot mask its own run.
        var item = new ModelDef
        {
            Name = "nwa_item", AnimScale = 1f, BMin = model.BMin, BMax = model.BMax,
            Nodes = [
                new() { Name = "item", Index = 0, Parent = -1, Kind = NodeKind.Dummy, Children = [1] },
                new() { Name = "tip", Index = 1, Parent = 0, Kind = NodeKind.Dummy }
            ],
            Anims = [new AnimDef
            {
                Name = "probe", Length = .5f, AnimRoot = "item",
                Nodes = [new AnimNode { Name = "item", Parent = -1 },
                         new AnimNode { Name = "tip", Parent = 0, Controllers = model.Anims[0].Nodes[1].Controllers }]
            }]
        };
        item.NodeByName["item"] = 0;
        item.NodeByName["tip"] = 1;
        SceneDb.ObjModel[c] = item;
        SceneDb.ObjSeamFlags[c] = (uint)SeamFlag.Composed;
        SceneDb.ObjScale[c] = 0.75f;
        SceneDb.ObjPos[c] = position;
        SceneDb.ObjRot[c] = Quaternion.Identity;
        DbScene.JoinNew(scene, piece);
        if (!PartTree.Build(piece, item)) throw new InvalidOperationException("No part tree on the test graft.");
        DbAnim.ObjectCreated(root);
        DbAnim.ObjectCreated(piece);
        try
        {
            DbAnim.ComposeFor(root);
            DbAnim.ComposeFor(piece);
            LiveArea.LookAt(root, piece, "tip", "quad", 60f, 30f, 8f);
            if (!DbAnim.LookAtMeasure(root, Vector3.UnitY, out _, out _))
                throw new InvalidOperationException("Alloy did not admit a named look.");
            DbAnim.EndLookAt(root);
            DbAnim.Animate(scene, .3f);
            if (DbAnim.LookAtMeasure(root, Vector3.UnitY, out _, out _))
                throw new InvalidOperationException("Alloy retained a completed look.");
            SceneDb.SetAttachTo(c, root);
            SceneDb.SetAttachPart(c, anchor);
            if (!SceneDb.PieceLink(root, piece)) throw new InvalidOperationException("Actor probe graft failed.");
            foreach (var (factor, opacity) in new[] { (1f, 1f), (1f, .25f), (.5f, .5f), (.5f, .5f), (1f, 1f) })
            {
                float scale = 1.25f * factor;
                bool changed = SceneDb.ObjScale[r] != scale;
                if (LiveArea.ActorVisuals(root, 1.25f, factor, opacity) != changed)
                    throw new InvalidOperationException("Incorrect actor scale invalidation.");
                DbAnim.ComposeFor(root);
                DbAnim.ComposeFor(piece);
                var tint = new Vector4(Vector3.One, opacity);
                if (SceneDb.ObjTint[r] != tint || SceneDb.ObjTint[c] != tint ||
                    SceneDb.HitObjAlpha[r] != opacity || SceneDb.HitObjAlpha[c] != opacity ||
                    SceneDb.PartAlpha[quad] != partAlpha || SceneDb.PartFade[quad] != partFade ||
                    SceneDb.ObjWorld[r].Translation != position || SceneDb.ObjWorld[r].M11 != scale ||
                    SceneDb.ObjScale[c] != .75f || SceneDb.ObjWorld[c].M11 != .75f * scale)
                    throw new InvalidOperationException($"Incorrect composed actor at scale {factor}, opacity {opacity}.");
            }
            CheckPlayback(scene, root);
            DbAnim.SetSynchronizeAnimations(piece, true);
            LiveArea.PlayAnimation(piece, "probe", -1f, RunFlags.NoFadeIn, 0);
            LiveArea.PlayAnimation(root, "probe", 1f, RunFlags.NoFadeIn | RunFlags.FadeOut, 0);
            DbAnim.Animate(scene, .1f);
            int tip = SceneDb.ObjPartFirst[c] + 1;
            DbAnim.GetAnimation(root, "probe", out float bodyTime, out _);
            DbAnim.GetAnimation(piece, "probe", out float graftTime, out _);
            if (MathF.Abs(graftTime - .4f) > .001f || MathF.Abs(bodyTime - .1f) > .001f ||
                MathF.Abs(SceneDb.PartPos[tip].X - .8f) > .001f || MathF.Abs(SceneDb.PartPos[quad].X - .2f) > .001f)
                throw new InvalidOperationException($"Incorrect synchronized graft playback. Body t={bodyTime} at {SceneDb.PartPos[quad]}, graft t={graftTime} at {SceneDb.PartPos[tip]}.");
            for (int n = 0; n < 7; n++) DbAnim.Animate(scene, .1f);
            if (DbAnim.CurrentAnimation(root) != null || DbAnim.CurrentAnimation(piece) != "probe")
                throw new InvalidOperationException("Graft lifetime was tied to the actor's one-shot.");
            LiveArea.PlayAnimation(root, "probe", 1f, RunFlags.NoFadeIn, 0);
            LiveArea.PlayAnimation(root, "strike", 1f, RunFlags.AddIn | RunFlags.FadeOut, .125f);
            DbAnim.GetAnimation(root, "strike", out float strikeTime, out _);
            if (DbAnim.CurrentAnimation(root) != "probe" || Math.Abs(strikeTime - .125f) > .0001f)
                throw new InvalidOperationException("Overlay lost the base run or starting phase.");
            LiveArea.PlayAnimation(root, "strike", 1f, RunFlags.EndOnly, 0);
            LiveArea.PlayAnimation(root, "strike", 1f, RunFlags.EndOnly, 0);
            if (DbAnim.GetAnimation(root, "strike", out strikeTime, out float strikeLength) != 0 ||
                strikeTime != -1f || strikeLength != .5f || DbAnim.CurrentAnimation(root) != "probe")
                throw new InvalidOperationException("Named end did not preserve the base run.");
            LiveArea.PlayAnimation(piece, "", 1f, 0, 0);
            if (DbAnim.CurrentAnimation(root) != "probe" || DbAnim.CurrentAnimation(piece) != null)
                throw new InvalidOperationException("Graft stop affected the body.");
            CheckDyeRows(piece);
        }
        finally
        {
            SceneDb.PieceDropAll(root);
            DbScene.ObjectDied(piece);
            DbAnim.ObjectRetired(piece);
            DbAnim.ObjectRetired(root);
            SceneDb.SetAttachTo(c, default);
            SceneDb.SetAttachPart(c, -1);
            PltColors.Free(piece);
            PartTree.Free(piece);
            SceneDb.ObjModel[c] = null;
            SceneDb.Objects.Free(piece);
        }
        RejectDyeRows(piece, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
        if (SceneDb.ObjPltRow.AsSpan(c * PltColors.Layers, PltColors.Layers).ContainsAnyExcept((ushort)0))
            throw new InvalidOperationException("A freed piece retained palette rows.");
    }

    // TakeFrame consumes the entire process's dirty lists. Run only in an isolated host.
    internal static unsafe string Run()
    {
        static void Require(bool ok, string step)
        {
            if (!ok) throw new InvalidOperationException($"Alloy scene probe failed at {step}");
        }

        FrameRegistryProbe.Check();
        CheckParticleRecords();
        LiveArea.CheckActorEventNames();
        Require(SceneFeedLightingSelfCheck.SelfCheck(new ExtenderLog()), "CX focus lighting and creature-light exclusion");
        Require(SceneDb.Scenes.Live == 0 && SceneDb.Cameras.Live == 0 &&
                SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 &&
                DbFeed.Retrying == 0 && DbGrid.Filed == 0, "empty database");

        var model = ProbeModel();

        LiveClient.RegisterObjectFactory(FrameRegistry.Global, new ExtenderLog());
        DbId scene = default, camera = default, obj = default;
        nint worldShell = 0, viewShell = 0;
        int slot = -1;
        try
        {
            fixed (byte* name = "sceneWorldNWNAnalog"u8) worldShell = SceneFactories.Scene(name);
            scene = Facade.SceneId(worldShell);
            Require(!scene.IsNull, "scene allocation");
            SceneDb.SceneIsWorld[scene.Index] = true;
            GrassField.CheckHostRecords(scene);

            camera = LiveArea.CreateWorldCamera(worldShell, "probe");
            viewShell = SceneDb.CamFacade[camera.Index];
            DbCamera.SetPosition(camera, Vector3.Zero);
            DbCamera.SetOrientation(camera, Quaternion.Identity);
            DbCamera.SetViewAngle(camera, 60f);
            DbCamera.SetClipDist(camera, .1f, 100f);
            Require(DbCamera.BuildView(camera, 0, 0, 640, 360, 640, 360, default, out var view)
                    && view.Valid && view.Perspective, "perspective view");
            Span<CullPlane> planes = stackalloc CullPlane[6];
            CullPass.Planes(view.View * view.Proj, planes, Vector3.Zero);

            obj = SceneDb.Objects.Alloc();
            Require(!obj.IsNull, "mesh object allocation");
            int o = obj.Index;
            DbFeed.InitObject(o);
            SceneDb.ObjKindOf[o] = ObjKind.Model;
            SceneDb.ObjModel[o] = model;
            SceneDb.ObjRot[o] = Quaternion.Identity;
            SceneDb.ObjScale[o] = 1f;
            DbScene.JoinNew(scene, obj);
            Require(PartTree.Build(obj, model) && SceneDb.ObjPartCount[o] == 2, "part tree");
            int root = SceneDb.ObjPartFirst[o], quad = root + 1;

            SceneDb.CamFollow[camera.Index] = obj;
            var rgb = new CX.Engine.Vec3 { X = .1f, Y = .25f, Z = .7f };
            ((delegate* unmanaged<nint, float, float, void>)SceneSlots.Table[18])(worldShell, -5, 45);
            ((delegate* unmanaged<nint, CX.Engine.Vec3*, void>)SceneSlots.Table[21])(worldShell, &rgb);
            ((delegate* unmanaged<nint, void>)SceneSlots.Table[20])(worldShell);
            FrameHoist.FoldFog(scene, default, out var fog);
            Require(fog.On && fog.Start == -5 && fog.End == 45 && fog.Colour == SceneDb.SceneFogColor[scene.Index],
                "scene fog through the stock frame fold");

            for (int step = 0; step < 2; step++)
            {
                var position = new Vector3(step * .5f, 0, -3);
                var world = Matrix4x4.CreateTranslation(position);
                SceneDb.ObjPos[o] = position;
                SceneDb.ObjSphere[o] = new Vector4(position, model.Radius);
                SceneDb.ObjWorld[o] = SceneDb.PartWorld[root] = SceneDb.PartWorld[quad] = world;
                SceneDb.Touch(obj, Dirty.Xform);

                const int flags = unchecked((int)0x80000021);
                var wind = new Vector3(1.25f, -.5f, .125f);
                WorldShaderInputs.HostCamera(camera, 43021, flags, wind);
                Require(AlloyRenderer.TimeOfDay == 43021 && AlloyRenderer.Rt.AreaFlags == flags &&
                        AlloyRenderer.Rt.AreaWind == wind, "paused clock, complete flags and custom wind");
                WorldShaderInputs.HostCamera(camera, 43021 + step * 16, flags, Vector3.UnitY);
                Require(AlloyRenderer.PlayerPos != position, "host did not write player position");
                CheckCameraRuntime(camera);
                Require(AlloyRenderer.TimeOfDay == 43021 + step * 16 && AlloyRenderer.Rt.AreaWind == Vector3.UnitY &&
                        AlloyRenderer.AreaWind() == Vector2.UnitY, "world clock and wind update");
                Require(AlloyRenderer.HasRuntime && AlloyRenderer.PlayerPos == position &&
                        AlloyRenderer.Rt.CamPos == DbCamera.PosOf(camera) && AlloyRenderer.Rt.CamFocus == position &&
                        MathF.Abs(AlloyRenderer.Rt.CamDist - position.Length()) < .00001f, $"camera tracking frame {step}");
                WorldShaderInputs.HostTarget(camera, 2, 1, 19, 58, -1, new(3f, 5f), 10f, position, Vector4.UnitX);
                var target = System.Text.Json.JsonSerializer.SerializeToElement(WorldShaderInputs.TargetStats);
                Require(target.GetProperty("active").GetBoolean() && target.GetProperty("origin").GetInt32() == 1 &&
                        target.GetProperty("spell").GetInt32() == 58 && target.GetProperty("range").GetSingle() == 10f &&
                        target.GetProperty("x").GetSingle() == position.X, "spell target shader inputs");
                int writes = DbFeed.TakeFrame();
                Require(writes == 1 && DbFeed.Retrying == 0, $"frame {step} staging");
                if (step == 0)
                {
                    slot = SceneDb.PartSlot[quad];
                    Require(DbFeed.LastSeated == 1 && AlloyRenderer.DbSlot(slot), "initial draw slot");
                    int recipe = SceneDb.PartRecipe[quad];
                    Require(recipe >= 0 && MeshArenaDraw.Draw(DrawRecipe.Range(recipe), 0,
                            out int count, out _, out _) && count == 6, "resident triangle indices");
                }
                else
                {
                    Require(DbFeed.LastRewritten == 1 && SceneDb.PartSlot[quad] == slot, "motion in place");
                }
                Require(AlloyRenderer._dData[slot].Model == world, "staged model matrix");
                Require(DbFeed.Visible(scene, planes, 0) == 1 && DbFeed.VisibleSlot(0) == slot, "camera visibility");
                Require(DbFeed.TakeFrame() == 0, "unchanged frame");
            }

            SceneDb.CamFollow[camera.Index] = default;
            WorldShaderInputs.HostCamera(camera, 0, 0, default);
            CheckCameraRuntime(camera);
            Require(!System.Text.Json.JsonSerializer.SerializeToElement(WorldShaderInputs.TargetStats)
                    .GetProperty("active").GetBoolean(), "target retirement on camera release");
            Require(!AlloyRenderer.HasRuntime && AlloyRenderer.PlayerPos == default &&
                    AlloyRenderer.TimeOfDay == 0 && AlloyRenderer.AreaWind() == default, "camera follow release");
            // A new player instance can arrive in the same generation. The
            // desktop publishes before Draw has attached this frame's follow.
            WorldShaderInputs.HostTarget(camera, 2, 1, 0, 367, -1, new(6.67f, 0f), 20f, Vector3.Zero, Vector4.One);
            WorldShaderInputs.HostCamera(camera, 1, 0, default);
            CheckCameraRuntime(camera);
            Require(!System.Text.Json.JsonSerializer.SerializeToElement(WorldShaderInputs.TargetStats)
                    .GetProperty("active").GetBoolean(), "no preview without a follow object");
            WorldShaderInputs.HostTarget(camera, 2, 1, 0, 367, -1, new(6.67f, 0f), 20f, Vector3.Zero, Vector4.One);
            SceneDb.CamFollow[camera.Index] = obj;
            WorldShaderInputs.HostCamera(camera, 2, 0, default);
            CheckCameraRuntime(camera);
            Require(AlloyRenderer.HasRuntime && System.Text.Json.JsonSerializer.SerializeToElement(WorldShaderInputs.TargetStats)
                    .GetProperty("active").GetBoolean(), "target with newly attached follow");
            WorldShaderInputs.ReleaseHostCamera(camera);
            SceneDb.CamFollow[camera.Index] = default;
            SceneDb.ObjVisible[o] = false;
            SceneDb.Touch(obj, Dirty.Visible);
            Require(DbFeed.TakeFrame() == 0 && DbFeed.Visible(scene, planes, 0) == 0, "hide");
            SceneDb.ObjVisible[o] = true;
            SceneDb.Touch(obj, Dirty.Visible);
            Require(DbFeed.TakeFrame() == 0 && DbFeed.Visible(scene, planes, 0) == 1 &&
                    DbFeed.VisibleSlot(0) == slot, "show retained slot");
            CheckActorVisuals(scene, obj, model, root, quad);
        }
        finally
        {
            WorldShaderInputs.ReleaseHostCamera(camera);
            if (SceneDb.Objects.Valid(obj))
            {
                DbScene.Leave(scene, obj);
                PartTree.Free(obj);
                SceneDb.ObjModel[obj.Index] = null;
                SceneDb.Objects.Free(obj);
            }
            WorldShaderInputs.UnbindWorldInputs(camera);
            if (viewShell != 0) ((delegate* unmanaged<nint, void>)CameraSlots.Table[1])(viewShell);
            DbFeed.TakeFrame();
            DrawRecipe.Forget(model);
            if (SceneDb.Scenes.Valid(scene))
            {
                // No area was loaded, so there are no global area caches to revoke.
                SceneDb.SceneIsWorld[scene.Index] = false;
                ((delegate* unmanaged<nint, void>)SceneSlots.Table[1])(worldShell);
            }
            SceneDb.Cameras.TakeDirty();
            SceneDb.Scenes.TakeDirty();
        }

        Require(!AlloyRenderer.DbSlot(slot) && SceneDb.Objects.Live == 0 && SceneDb.Parts.Live == 0 &&
                SceneDb.Cameras.Live == 0 && SceneDb.Scenes.Live == 0 && DbGrid.Filed == 0 &&
                DbFeed.TakeFrame() == 0 && DbFeed.Retrying == 0, "record cleanup");
        return "Alloy CPU isolated grass records and settings, 120-byte particles, one-shot + loop in both directions, add-in overlay + named end, independent graft runs, absolute PLT rows + release, actor scale + graft fade, spell target, shader clock + wind, scene fog + camera follow, 1 mesh, 6 indices, writes new=1 idle=0 moved=1, visible=1/0/1, released";
    }
}
