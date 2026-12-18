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
