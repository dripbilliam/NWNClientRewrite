using CX.Alloy.Db;
using CX.Services.Nui;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection
{
    public NuiModelView.IViewport? OpenBlank(int row, string model, int width, int height,
        NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet,
        NuiModelGear.Dressing? armor) =>
        ReferenceEquals(LiveClient.NuiAppearances(), this)
            ? LiveArea.OpenNuiBlank(this, row, model, width, height, right, left, helmet, armor) : null;

    public NuiModelView.ICreature? Creature(uint? id) =>
        ReferenceEquals(LiveClient.NuiAppearances(), this) ? LiveClient.FrameArea?.NuiCreature(id, this) : null;
}

internal sealed partial class LiveArea
{
    internal NuiModelView.ICreature? NuiCreature(uint? requested, ChatConnection chat) =>
        AdmittedNuiCreature(requested, chat);

    private sealed partial class Body : NuiModelView.ICreature
    {
        private ChatConnection? CurrentSource =>
            LiveClient.NuiAppearances() is { } chat &&
            ReferenceEquals(this, LiveClient.FrameArea?.AdmittedNuiCreature(ActorId, chat)) ? chat : null;

        int NuiModelView.ICreature.Appearance => Motion.Appearance;
#if NWNANALOG_STANDALONE
        string? NuiModelView.ICreature.AppearanceCell(string column) =>
            CurrentSource?.AppearanceCell(Motion.Appearance, column);
#endif
#if !NWNANALOG_STANDALONE
        internal event Action<int, NuiSourceLight>? LightState;
#endif

        NuiSourceEffect[] NuiModelView.ICreature.Effects()
        {
            // CX can reread VFX policy before it replaces its previous
            // creature reference. A retired body has no effects to mirror.
            if (!SceneDb.Objects.Valid(Root)) return [];
            var effects = CurrentSource?.NuiEffectSources(ActorId) ??
                throw new InvalidOperationException("Retired NUI effect source.");
#if !NWNANALOG_STANDALONE
            // Physical attachment can change without a change to CX's row,
            // part or transform. Only already-admitted riders listen here.
            if (LightState is { } publish)
                foreach (ref readonly var effect in effects.AsSpan())
                    if (effect.Light is { } light) publish(effect.Id, light);
#endif
            return effects;
        }
        string? NuiModelView.ICreature.Idle => CurrentSource?.NuiCreatureIdle(ActorId);
        NuiModelView.IViewport? NuiModelView.ICreature.Open(int width, int height,
            NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left, NuiItemIcons.WearModel? helmet,
            NuiModelGear.Dressing? armor) =>
            CurrentSource is { } chat ? OpenNuiCreatureViewport(chat, this, width, height,
                Motion.Appearance, right, left, helmet, armor) : null;
    }

    // The actor admission, not the reusable network number, owns this appearance.
    // A selected player and the corresponding object target share the same owner.
    private Body? AdmittedNuiCreature(uint? requested, ChatConnection chat)
    {
        if ((requested ?? _playerId) is not uint id || !_actors.TryGetValue(id, out var body) ||
            body.IsItem || !body.Posed || body.AdmissionOpen || _incompleteActors.Contains(id) ||
            body.Motion.Owner != body.Root || !SceneDb.Objects.Valid(body.Root) ||
            SceneDb.ObjScene[body.Root.Index] != Scene || !_poseOwners.TryGetValue(body.Root, out var owner) ||
            !ReferenceEquals(body, owner) || chat.NuiCreatureCount(id) != body.Pieces.Count)
            return null;
        return body;
    }

    internal static (DbId[] Parts, int Row, string? Idle) NuiTrialCreature(uint? requested)
    {
        if (LiveClient.FrameArea is not { } area || LiveClient.NuiAppearances() is not { } chat ||
            area.AdmittedNuiCreature(requested, chat) is not { } actor)
            return ([], -1, null);
        if (!requested.HasValue) LiveClient.NuiTrialProbe?.ObservePlayerSource(chat, actor, actor.ActorId, actor.Root);
        return (actor.Pieces.ToArray(), actor.Motion.Appearance, chat.NuiCreatureIdle(actor.ActorId));
    }
}
