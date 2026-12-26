#if NWNANALOG_STANDALONE
using CX.Alloy;
using CX.Framework;

namespace CX.Services.Nui;

internal static unsafe partial class NuiModelView
{
    // A server number can be reused. The actor admission is the identity,
    // shared with the live scene until the body is withdrawn or rebuilt.
    internal interface ICreature
    {
        int Appearance { get; }
        string? AppearanceCell(string column);
        string? Idle { get; }
        NuiSourceEffect[] Effects();
        IViewport? Open(int width, int height, NuiItemIcons.WearModel? right, NuiItemIcons.WearModel? left,
            NuiItemIcons.WearModel? helmet, NuiModelGear.Dressing? armor);
    }

    private static Func<uint?, ICreature?>? _creatureSource;
    internal static ICreature? AdmittedCreature(uint? clientId) => _creatureSource?.Invoke(clientId);

    private sealed partial class ViewData
    {
        public ICreature? CreatureSource;
    }

    private static ICreature? CurrentCreature(ViewData v) => v.Tgt.FollowsCreature
        ? AdmittedCreature(v.Tgt.Kind == TargetKind.Player ? null : CreatureId(v))
        : null;

    private static bool BindCreature(ViewState s, ViewData v, uint texture)
    {
        var actor = CurrentCreature(v);
        var table = v.Tgt.Kind == TargetKind.Appearance ? CurrentAppearance : null;
        if (!ReferenceEquals(actor, v.CreatureSource) || !ReferenceEquals(table, v.AppearanceSource) || !CurrentItem(v))
        {
            if (v.Built) Teardown(s, v, texture);
            ForgetItem(v);
            v.CreatureSource = actor;
            v.AppearanceSource = table;
            v.BuildFailed = false;
        }
        return actor != null;
    }

    private static bool OpenCreature(ViewData v, ICreature actor, bool idle)
    {
        // No overrides are admitted yet. Open the actual equipped appearance.
        if (!OpenMounted(v, actor.Open(v.W, v.H, null, null, null, null))) return false;
        return !idle || StartIdle(v, actor.Idle);
    }

    private static bool StartIdle(ViewData v, string? clip)
    {
        if (!string.IsNullOrEmpty(clip) && NuiModelPose.Play(v.Slot.Doll.Model, clip, 1f, true)) return true;
        NuiModelDoll.Destroy(v.Slot);
        Refuse(v.Key, "target", Policy(v.Key, "target", ""), string.IsNullOrEmpty(clip)
            ? "no creature idle input" : $"creature has no idle animation '{clip}'");
        return false;
    }

    // Original-game initialization installs hooks and enables Prepare/Loaded.
    // A standalone owner supplies an actual viewport and uses CX's Frame and Show.
    internal static void InstallStandalone(ExtenderLog log, Func<string, int, int, IViewport?> open,
        Func<uint?, ICreature?> creature, Func<IAppearanceTable?> appearance)
    {
        ArgumentNullException.ThrowIfNull(log);
        ArgumentNullException.ThrowIfNull(open);
        ArgumentNullException.ThrowIfNull(creature);
        ArgumentNullException.ThrowIfNull(appearance);
        if (_openViewport != null || _s.Ready || !GuiPass.Capturing || _s.Views.Count != 0 ||
            !FrameRegistry.Global.Register(FramePhase.PrePresent, 1, Frame, "NuiModelView.frame", log))
            throw new InvalidOperationException("Cannot install CX model views.");
        _s.Log = log;
        _openViewport = open;
        _creatureSource = creature;
        _appearanceSource = appearance;
    }

    // A card can outlive its last Show by LingerMs. A retiring module cannot
    // lend its scenes or resource catalog to the next one, even during linger.
    internal static void ReleaseAreaViews()
    {
        if (_openViewport == null) return;
        for (int i = _s.Views.Count - 1; i >= 0; --i)
            if (_s.Views[i].Owned) Release(_s, _s.Views[i]);
    }

    internal static void ReleaseStandalone()
    {
        if (_openViewport == null) return;
        ReleaseAreaViews();
        if (_s.Views.Count != 0) throw new InvalidOperationException("Live CX window model views at shutdown.");
        lock (_s.Jobs)
        {
            // The last view has been released. Queued names have no consumer.
            _s.Jobs.Clear();
            _s.JobN = 0;
        }
        _s.CapSaid = false;
        _s.Log = null;
        _creatureSource = null;
        _appearanceSource = null;
        _openViewport = null;
    }
}
#endif
