using System.Numerics;

namespace CX.Framework;

// The DB emitter pool uses CX.Engine.Particle as its own in-memory record.
// Bind only this record from the pinned CX build table. The standalone host
// has no nwmain executable and must never select one as ClientBuilds.Current.
public static unsafe partial class EngineLayout
{
    static EngineLayout()
    {
        const string name = "layout/8193.37-17.tsv";
        using var input = typeof(EngineLayout).Assembly.GetManifestResourceStream(name)
            ?? throw new InvalidDataException("Missing CX particle layout.");
        using var reader = new StreamReader(input);
        var build = ClientBuilds.Parse(reader.ReadToEnd(), name);
        if (build.Errors.Count != 0)
            throw new InvalidDataException("Malformed CX build table: " + build.Errors[0]);

        int Value(string field) => build.Offsets.TryGetValue("Particle." + field, out var pair)
            && pair.Windows is int n ? n : throw new InvalidDataException($"Missing Particle.{field}.");

        ParticleStride = Value("stride");
        if (ParticleStride != 120) throw new InvalidDataException("Unexpected pinned particle size.");
        bool[] occupied = new bool[ParticleStride];
        int Member(string field, int size)
        {
            int offset = Value(field);
            if (offset < 0 || offset > ParticleStride - size || offset % Math.Min(size, 4) != 0)
                throw new InvalidDataException($"Invalid particle field {field}.");
            for (int i = offset; i < offset + size; ++i)
            {
                if (occupied[i]) throw new InvalidDataException($"Overlapping particle field {field}.");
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
    }

    internal static void RequireParticleLayout()
    {
        if (ParticleStride != 120 || ParticleAge + sizeof(float) != ParticleStride)
            throw new InvalidOperationException("Alloy cannot safely allocate its particle pool.");
    }
}
