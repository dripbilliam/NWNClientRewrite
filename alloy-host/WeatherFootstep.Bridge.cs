#if NWNANALOG_STANDALONE
using System;
using System.Numerics;
using System.Text;
using CX.Alloy.Db;
using CX.Services.Anim;

namespace CX.Alloy;

internal static unsafe partial class Weather
{
    // The sound device and active game tables belong to the caller. An empty
    // column is the ordinary surface sound that follows a false hook result.
    internal delegate bool PlayStep(int row, byte group, string column);

    internal static (int Prints, int Splashes, int Wet, int Snow, int Sheltered) StepCounts =>
        (_prints, _footSplashes, _stepCounts.Wet, _stepCounts.Snow, _stepCounts.Sheltered);

    internal static bool? StandaloneFootstep(DbId body, uint id, int own, int appearance, int size,
        bool soft, bool skip, bool player, int surface, StepGround ground, PlayStep play)
    {
        RequireAreaInputs();
        if (_wetArmed || !PoseInputs.Live(body) || (SceneDb.ObjFlags[body.Index] & ObjFlag.Creature) == 0)
            throw new InvalidOperationException("Footstep needs a current standalone creature.");
        if (_contactGround.HasValue) throw new InvalidOperationException("Nested standalone contact.");
        ArgumentNullException.ThrowIfNull(ground.MaterialAt);
        ArgumentNullException.ThrowIfNull(ground.ReadRow);
        ArgumentNullException.ThrowIfNull(play);
        ref readonly Matrix4x4 world = ref SceneDb.ObjWorld[body.Index];
        Vector3 at = world.Translation;
        bool active = BeginStep(out bool weatherSurface);
        bool open = StepOpen(at, weatherSurface);
        var s = new StepFacts(at, new Vector2(world.M21, world.M22), id, open, own, appearance, size, soft, body, surface);
        StepKind kind;
        _contactGround = ground;
        try { kind = active ? Contact(in s, Shown(SceneDb.ObjTint[body.Index].W), weatherSurface) : StepKind.Engine; }
        finally { _contactGround = null; }
        int row = skip ? -1 : StepRow(in s);
        if (row != -1)
        {
            byte group = StepGroup(in s, player);
            if (kind != StepKind.Engine && play(row, group, Encoding.ASCII.GetString(StepColumnName(kind, PickStep()))))
                CountSound(kind);
            else
                play(row, group, string.Empty);
        }
        return weatherSurface ? open : null;
    }
}
#endif
