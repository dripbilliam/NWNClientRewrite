using System.Numerics;

namespace CX.Framework;

// Bind the host-owned records from the pinned CX build table.
// This host has no nwmain executable and never sets ClientBuilds.Current.
public static unsafe partial class EngineLayout
{
    // Through the last member read by CX.Engine.ShaderExposedRuntimeData.
    internal const int HostRuntimeBytes = 0xa4;

    static EngineLayout()
    {
#if NWNANALOG_STANDALONE
        // CX has already populated its readonly fields and registry from the release table.
        if (MissingCount != 0) throw new InvalidDataException($"Incomplete native CX layout ({MissingCount} missing).");
        RequireParticleLayout();
        RequireHostRuntimeLayout();
#else
        const string name = "layout/8193.37-17.tsv";
        using var input = typeof(EngineLayout).Assembly.GetManifestResourceStream(name)
            ?? throw new InvalidDataException("Missing CX record layouts.");
        using var reader = new StreamReader(input);
        var build = ClientBuilds.Parse(reader.ReadToEnd(), name);
        if (build.Errors.Count != 0)
            throw new InvalidDataException("Malformed CX build table: " + build.Errors[0]);

        string record = "Particle";
        int Value(string field) => build.Offsets.TryGetValue(record + "." + field, out var pair)
            && pair.Windows is int n ? n : throw new InvalidDataException($"Missing {record}.{field}.");

        ParticleStride = Value("stride");
        if (ParticleStride != 120) throw new InvalidDataException("Unexpected pinned particle size.");
        bool[] occupied = new bool[ParticleStride];
        int Member(string field, int size)
        {
            int offset = Value(field);
            if (offset < 0 || offset > occupied.Length - size || offset % Math.Min(size, 4) != 0)
                throw new InvalidDataException($"Invalid {record}.{field}.");
            for (int i = offset; i < offset + size; ++i)
            {
                if (occupied[i]) throw new InvalidDataException($"Overlapping {record}.{field}.");
                occupied[i] = true;
            }
            return offset;
        }

        ParticlePos = Member("pos", sizeof(Vector3));
        ParticlePrevPos = Member("prevPos", sizeof(Vector3));
        ParticleRoll = Member("roll", sizeof(float));
        ParticleQuat = Member("quat", sizeof(CX.Engine.Quat));
        ParticleFrame = Member("frame", sizeof(int));
        ParticleFrameTime = Member("frameTime", sizeof(float));
        ParticleSplatNormal = Member("splatNormal", sizeof(Vector3));
        ParticleSplat = Member("splat", sizeof(byte));
        ParticleAge = Member("age", sizeof(float));
        ParticleVel = Member("vel", sizeof(Vector3));
        ParticleInhVel = Member("inhVel", sizeof(Vector3));
        ParticleInhDecay = Member("inhDecay", sizeof(float));
        RequireParticleLayout();

        // The seam allocates real Gob and Part shells. Bind every embedded
        // list and lerp before enabling that allocation. Offset zero is the vptr.
        record = "LerpFloat";
        LerpFloatSizeof = Value("sizeof");
        if (LerpFloatSizeof != 0x40 || Value("declared") != 0)
            throw new InvalidDataException("Unexpected CX visual transform layout.");
        occupied = new bool[LerpFloatSizeof];
        LerpDeclared = Value("declared");
        LerpValue = Member("value", sizeof(float));
        LerpFrom = Member("from", sizeof(float));

        record = "Part";
        PartGetWorldSlot = Value("vtbl.GetWorld");
        record = "Gob";
        SeamGobSizeof = Value("seamSizeof");
        if (SeamGobSizeof != 0x4c0 || PartGetWorldSlot != 3 * sizeof(nint))
            throw new InvalidDataException("Unexpected CX object or part layout.");
        occupied = new bool[SeamGobSizeof];
        Array.Fill(occupied, true, 0, sizeof(nint));
        GobSafePointers = Member("safePointers", sizeof(CX.Engine.ExoArrayRec));
        SeamGobForceAnim = Member("seamForceAnim", sizeof(byte));
        GobInView = Member("inView", sizeof(byte));
        GobPropagateHilite = Member("propagateHilite", sizeof(byte));
        SeamGobAnimEnabled = Member("seamAnimEnabled", sizeof(byte));
        SeamGobName = Member("seamName", 0x40);
        GobNode = Member("node", sizeof(nint));
        GobScene = Member("scene", sizeof(nint));
        GobPartTree = Member("partTree", sizeof(nint));
        GobPosition = Member("position", sizeof(Vector3));
        GobRot = Member("rot", sizeof(CX.Engine.Quat));
        GobAnimRuns = Member("animRuns", sizeof(nint));
        GobAnimRunCount = Member("animRunCount", sizeof(int));
        SeamGobShadows = Member("seamShadows", sizeof(short));
        GobColourMul = Member("colourMul", sizeof(short));
        GobSelfIllum = Member("selfIllum", sizeof(short));
        GobColour = Member("colour", sizeof(Vector3));
        GobAlpha = Member("alpha", sizeof(float));
        GobFadeAlpha = Member("fadeAlpha", sizeof(float));
        GobEmissive = Member("emissive", sizeof(Vector3));
        GobBoundsMin = Member("boundsMin", sizeof(Vector3));
        GobBoundsMax = Member("boundsMax", sizeof(Vector3));
        GobRadius = Member("radius", sizeof(float));
        GobCentre = Member("centre", sizeof(Vector3));
        SeamGobPersonalSpace = Member("seamPersonalSpace", sizeof(byte));
        GobWindSource = Member("windSource", sizeof(byte));
        GobWindStrength = Member("windStrength", sizeof(float));
        GobTileData = Member("tileData", sizeof(nint));
        GobLookAt = Member("lookAt", sizeof(nint));
        GobSyncHier = Member("syncHier", sizeof(byte));
        GobScaleLerp = Member("scaleLerp", 10 * LerpFloatSizeof);
        GobLodLevel = Member("lodLevel", sizeof(int));
        GobLodNear = Member("lodNear", sizeof(float));
        GobLodFar = Member("lodFar", sizeof(float));
        GobAttach = Member("attach", sizeof(nint));
        GobCallbacks = Member("callbacks", sizeof(CX.Engine.ExoArrayRec));
        GobExternalData = Member("externalData", sizeof(nint));
        GobExternalType = Member("externalType", sizeof(int));
        GobScaleBase = Member("scaleBase", sizeof(float));
        SeamGobScaleChannel = Member("seamScaleChannel", 2 * sizeof(float));
        SeamGobAttachList = Member("seamAttachList", sizeof(CX.Engine.ExoArrayRec));
        SeamGobTriMeshArea = Member("seamTriMeshArea", sizeof(float));
        GobDeleteSlot = Value("vtbl.Delete");
        GobPlayAnimationSlot = Value("vtbl.PlayAnimation");
        GobSetColorShiftingSlot = Value("vtbl.SetColorShifting");

        // SceneFns writes the name and fog on construction. SceneShell and
        // Facade use the list words through retirement, even for an empty area.
        record = "CallBack";
        SeamCallBackSizeof = Value("seamSizeof");
        if (SeamCallBackSizeof != 0x30) throw new InvalidDataException("Unexpected CX callback size.");
        occupied = new bool[SeamCallBackSizeof];
        SeamCallBackName = Member("seamName", 0x20);
        SeamCallBackFn = Member("seamFn", sizeof(nint));
        SeamCallBackData = Member("seamData", sizeof(nint));
        if (SeamCallBackName != 0 || SeamCallBackFn != 0x20 || SeamCallBackData != 0x28)
            throw new InvalidDataException("Unexpected CX callback fields.");

        record = "CAurBehavior";
        occupied = new bool[0x90];
        Array.Fill(occupied, true, 0, sizeof(nint));
        BehaviorDeps = Member("deps", sizeof(nint));
        BehaviorDepCount = Member("depCount", sizeof(int));
        BehaviorOwner = Member("owner", sizeof(nint));
        BehaviorTarget = Member("target", sizeof(nint));
        record = "CAurBehaviorCameraFollow";
        BehaviorTargetObj = Value("target");
        if (BehaviorTargetObj != BehaviorTarget) throw new InvalidDataException("CX follow target layout mismatch.");
        FollowFocus = Member("focus", sizeof(Vector3));
        FollowOffset = Member("offset", sizeof(Vector3));
        FollowDist = Member("dist", sizeof(float));
        FollowZoomVel = Member("zoomVel", sizeof(float));
        FollowLag = Member("lag", sizeof(float));
        FollowYaw = Member("yaw", sizeof(float));
        FollowYawVel = Member("yawVel", sizeof(float));
        FollowPitch = Member("pitch", sizeof(float));
        FollowPitchVel = Member("pitchVel", sizeof(float));
        FollowYawClamp = Member("yawClamp", sizeof(float));
        FollowYawMin = Member("yawMin", 2 * sizeof(float));
        FollowPitchClamp = Member("pitchClamp", sizeof(float));
        FollowPitchMin = Member("pitchMin", 2 * sizeof(float));
        FollowDistClamp = Member("distClamp", sizeof(float));
        FollowDistMin = Member("distMin", 2 * sizeof(float));
        FollowYawImpulse = Member("yawImpulse", sizeof(float));
        FollowPitchImpulse = Member("pitchImpulse", sizeof(float));

        // NuiModelView calls the primary CAurCamera interface on our CX facade.
        record = "CAurCamera";
        CameraSetPositionSlot = Value("vtbl.SetPosition");
        CameraSetOrientationSlot = Value("vtbl.SetOrientation");
        CameraSetViewAngleSlot = Value("vtbl.SetViewAngle");
        CameraSetClipDistSlot = Value("vtbl.SetClipDist");

        record = "Camera";
        SeamCameraSizeof = Value("seamSizeof");
        SeamCameraGobSub = Value("seamGobSub");
        if (SeamCameraSizeof != 0xe70 || SeamCameraGobSub != sizeof(nint))
            throw new InvalidDataException("Unexpected pinned CX camera size.");
        occupied = new bool[SeamCameraSizeof];
        Array.Fill(occupied, true, 0, SeamCameraGobSub + sizeof(nint));
        CameraScene = Member("scene", sizeof(nint));
        CamPos = Member("pos", sizeof(Vector3));
        CamRot = Member("rot", sizeof(CX.Engine.Quat));
        CamViewAngle = Member("viewAngle", sizeof(float));
        CamNear = Member("near", sizeof(float));
        CamFar = Member("far", sizeof(float));
        CamViewX = Member("viewX", sizeof(float));
        CamViewY = Member("viewY", sizeof(float));
        CamViewW = Member("viewW", sizeof(float));
        CamViewH = Member("viewH", sizeof(float));
        CamKeyholeState = Member("keyholeState", 24);
        if (CamKeyholeState + 24 != SeamCameraSizeof || CamPos != SeamCameraGobSub + GobPosition ||
            CamRot != SeamCameraGobSub + GobRot || CameraScene != SeamCameraGobSub + GobScene)
            throw new InvalidDataException("Inconsistent camera and contained Gob layout.");

        record = "Scene";
        SeamSceneSizeof = Value("seamSizeof");
        if (SeamSceneSizeof != 0x518)
            throw new InvalidDataException("Unexpected CX scene size.");
        occupied = new bool[SeamSceneSizeof];
        Array.Fill(occupied, true, 0, sizeof(nint));
        SeamSceneSafeList = Member("seamSafeList", sizeof(CX.Engine.ExoArrayRec));
        SceneName = Member("name", 0x40);
        SceneGobs = Member("gobs", sizeof(nint));
        SceneGobCount = Member("gobCount", sizeof(int));
        SceneFogEnable = Member("fogEnable", sizeof(int));
        SceneFogStart = Member("fogStart", sizeof(float));
        SceneFogEnd = Member("fogEnd", sizeof(float));
        SceneFogColor = Member("fogColor", sizeof(Vector3));
        SceneLightManager = Member("lightManager", sizeof(nint));
        SceneWindManager = Member("windManager", sizeof(nint));
        SceneBspRoot = Member("bspRoot", sizeof(nint));
        if (SeamSceneSafeList != GobSafePointers || SceneName + 0x40 != SceneGobs ||
            SceneGobCount != SceneGobs + sizeof(nint) || SceneWindManager != 0x160)
            throw new InvalidDataException("Unexpected pinned CX scene layout.");

        // SeedWind consults this size even when the native ctor is absent.
        record = "WindManager";
        WindManagerSize = Value("size");
        if (WindManagerSize != 0x870)
            throw new InvalidDataException("Unexpected CX scene wind manager size.");

        record = "(abi)";
        occupied = new bool[2 * sizeof(nint)];
        ListItems = Member("list.items", sizeof(nint));
        ListItemCount = Member("list.count", sizeof(int));
        record = "CAurGrassInfo";
        GrassInfoStride = Value("stride");
        if (GrassInfoStride != 0x54 || ListItems != 0 || ListItemCount != sizeof(nint))
            throw new InvalidDataException("Unexpected pinned grass or list layout.");
        occupied = new bool[GrassInfoStride];
        GrassInfoName = Member("name", 32);
        GrassInfoDensity = Member("density", sizeof(float));
        GrassInfoHeight = Member("height", sizeof(float));
        GrassInfoDiffuse = Member("diffuse", sizeof(Vector3));
        GrassInfoAmbient = Member("ambient", sizeof(Vector3));
        GrassInfoProb = Member("prob", sizeof(Vector4));
        GrassInfoInUse = Member("inUse", sizeof(byte));

        // Publishing the runtime pointer enables all the generated readers,
        // including fields that the host has no live values for yet.
        record = "ShaderExposedRuntimeData";
        occupied = new bool[HostRuntimeBytes];
        RtModuleHour = Member("moduleHour", sizeof(int));
        RtModuleDay = Member("moduleDay", sizeof(int));
        RtModuleMonth = Member("moduleMonth", sizeof(int));
        RtModuleYear = Member("moduleYear", sizeof(int));
        RtModuleTimeIntoTransition = Member("moduleTimeIntoTransition", sizeof(float));
        RtModuleTransitionTime = Member("moduleTransitionTime", sizeof(float));
        RtTimeOfDay = Member("timeOfDay", sizeof(int));
        RtModuleDawnHour = Member("moduleDawnHour", sizeof(int));
        RtModuleDuskHour = Member("moduleDuskHour", sizeof(int));
        RtModuleMinutesPerHour = Member("moduleMinutesPerHour", sizeof(int));
        RtAreaWind = Member("areaWind", sizeof(Vector3));
        RtAreaWeatherType = Member("areaWeatherType", sizeof(int));
        RtAreaWeatherDensity = Member("areaWeatherDensity", sizeof(float));
        RtAreaFlags = Member("areaFlags", sizeof(int));
        RtMouseX = Member("mouseX", sizeof(int));
        RtMouseY = Member("mouseY", sizeof(int));
        RtMouseButtons = Member("mouseButtons", sizeof(int));
        RtPlayerPos = Member("playerPos", sizeof(Vector3));
        RtCamPos = Member("camPos", sizeof(Vector3));
        RtCamPitch = Member("camPitch", sizeof(float));
        RtCamDist = Member("camDist", sizeof(float));
        RtCamFocus = Member("camFocus", sizeof(Vector3));
        RtDialogCamera = Member("dialogCamera", sizeof(byte));
        RtInCutscene = Member("inCutscene", sizeof(int));
        RequireHostRuntimeLayout();

#endif
        // NuiFlush and NuiWindows use the layout of our actual native queue.
        var nk = NWNAnalog.AlloyHost.NuklearContext.NativeLayout;
        NkCtxDeltaTime = nk.Delta;
        NkCtxDrawCmdCount = nk.Count;
        NkCtxDrawCmdOffset = nk.Offset;
        NkCtxMemPtr = nk.Memory;
        NkCtxMemAllocated = nk.Allocated;
        NkCtxWindowBegin = nk.Begin;
        NkCtxSeq = nk.Seq;
        NkWinNext = nk.Next;
        NkWinSeq = nk.WinSeq;
        NkWinName = nk.WinName;
        NkWinFlags = nk.WinFlags;
        NkWinBounds = nk.WinBounds;
        NkWinBufBegin = nk.WinBufBegin;
        NkWinBufEnd = nk.WinBufEnd;
        NkWinBufLast = nk.WinBufLast;
        NkCmdType = nk.CmdType;
        NkCmdNext = nk.CmdNext;
        NkCmdScissorX = nk.CmdScissorX;
        NkCmdScissorY = nk.CmdScissorY;
        NkCmdScissorW = nk.CmdScissorW;
        NkCmdScissorH = nk.CmdScissorH;
        NkCmdRectFilledX = nk.CmdRectFilledX;
        NkCmdRectFilledY = nk.CmdRectFilledY;
        NkCmdRectFilledW = nk.CmdRectFilledW;
        NkCmdRectFilledH = nk.CmdRectFilledH;
        NkCmdLineColor = nk.CmdLineColor;
        NkCmdCurveColor = nk.CmdCurveColor;
        NkCmdRectColor = nk.CmdRectColor;
        NkCmdRectFilledColor = nk.CmdRectFilledColor;
        NkCmdRectMultiLeft = nk.CmdRectMultiLeft;
        NkCmdCircleColor = nk.CmdCircleColor;
        NkCmdCircleFilledColor = nk.CmdCircleFilledColor;
        NkCmdArcColor = nk.CmdArcColor;
        NkCmdArcFilledColor = nk.CmdArcFilledColor;
        NkCmdTriangleColor = nk.CmdTriangleColor;
        NkCmdTriangleFilledColor = nk.CmdTriangleFilledColor;
        NkCmdPolygonColor = nk.CmdPolygonColor;
        NkCmdPolygonFilledColor = nk.CmdPolygonFilledColor;
        NkCmdPolylineColor = nk.CmdPolylineColor;
        NkCmdTextBackground = nk.CmdTextBackground;
        NkCmdImageHandle = nk.CmdImageHandle;
        NkCmdImageColor = nk.CmdImageColor;
    }

    internal static void RequireHostRuntimeLayout()
    {
        if (RtPlayerPos != 0x4c || RtCamPos != 0x64 || RtCamPitch != 0x84 || RtCamDist != 0x8c
            || RtCamFocus != 0x90 || RtInCutscene + sizeof(int) != HostRuntimeBytes)
            throw new InvalidDataException("Unexpected pinned Alloy shader runtime layout.");
    }

    internal static void RequireParticleLayout()
    {
        if (ParticleStride != 120 || ParticleAge + sizeof(float) != ParticleStride)
            throw new InvalidOperationException("Alloy cannot safely allocate its particle pool.");
    }
}
