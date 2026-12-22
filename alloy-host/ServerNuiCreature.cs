using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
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

    internal static (DbId[] Parts, int Row, string? Idle) NuiTrialPlayer()
    {
        if (LiveClient.FrameArea is not { } area || LiveClient.NuiAppearances() is not { } chat ||
            area.AdmittedNuiCreature(null, chat) is not { } player)
            return ([], -1, null);
        return (player.Pieces.ToArray(), player.Motion.Appearance, chat.NuiCreatureIdle(player.ActorId));
    }
}
