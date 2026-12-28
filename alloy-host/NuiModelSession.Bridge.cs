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
        if ((actor == null && table == null) || v.BuildFailed) return false;
        if (v.Wear.Length != 0 && v.Slot.Gear.Input == null)
        {
            var input = NuiItemIcons.ModelInputs(v.WindowContext)
                ?? throw new InvalidOperationException("Lost the current window's equipment source.");
            v.Slot.Gear.Input = new(input, v.W, v.H, id => NuiItemIcons.Known(v.WindowContext, id));
        }
        return actor != null;
    }

    // A row has no world actor. Even while its table is unavailable or
    // its build failed, its wear string must never reach a game lookup.
    private static bool UsesWindowHands(ViewData v) =>
        v.Slot.Gear.Input != null || (v.WindowContext != 0 && v.Tgt.Kind == TargetKind.Appearance && v.Wear.Length != 0);

    private static void PlanMountedHands(ViewState s, ViewData v, uint texture)
    {
        if (v.BuildFailed || (v.Tgt.Kind == TargetKind.Appearance && v.AppearanceSource == null)) return;
        var gear = v.Slot.Gear;
        var hands = gear.Input ?? throw new InvalidOperationException("Missing window hand source.");
        try
        {
            NuiModelGear.Plan(gear, v.Wear, Environment.TickCount64);
            NuiModelGear.Sync(gear, 0, 0);
        }
        catch
        {
            // A catalog lookup can fail before an empty slot owns a viewport.
            if (v.Built) Teardown(s, v, texture);
            else NuiModelGear.Release(gear, 0, false);
            throw;
        }
        if (!hands.Changed && !gear.Dirty) return;
        hands.Changed = false;
        if (!v.Built) return;
        // Retire just the old viewport. The newly selected gear already
        // belongs to the replacement in this same CX slot.
        hands.Retain = true;
        try { Teardown(s, v, texture); }
        finally { hands.Retain = false; }
    }

    private static NuiModelGear.Dressing? MountedDressing(ViewData v) =>
        v.Slot.Gear is { Input: not null, Dress: var dress } && (dress.Armor || dress.Cloak) ? dress : null;

    private static bool OpenCreature(ViewData v, ICreature actor, bool idle)
    {
        var hands = v.Slot.Gear.Input;
        try
        {
            if (!OpenMounted(v, actor.Open(v.W, v.H, hands?.Right, hands?.Left, hands?.Helmet,
                MountedDressing(v)))) return false;
            return !idle || StartIdle(v, actor.Idle);
        }
        finally { ReleaseUnbuiltHands(v); }
    }

    private static void ReleaseUnbuiltHands(ViewData v)
    {
        // An empty slot will not call Destroy on release.
        if (v.Slot.Doll.Mounted == null && v.Slot.Gear.Input != null)
            NuiModelGear.Release(v.Slot.Gear, 0, false);
    }

    private static bool StartIdle(ViewData v, string? clip)
    {
        if (!string.IsNullOrEmpty(clip) && NuiModelPose.Play(v.Slot.Doll.Model, clip, 1f, true)) return true;
        NuiModelDoll.Destroy(v.Slot);
        Refuse(v.Key, "target", Policy(v.Key, "target", ""), string.IsNullOrEmpty(clip)
            ? "no creature idle input" : $"creature has no idle animation '{clip}'");
        return false;
    }

    private static bool _modelCapabilityRegistered;
    // A successful login can precede the first area. Check the providers
    // themselves without attempting any area reads during the handshake.
    private static bool ModelProvidersBound() =>
        _openViewport != null && _creatureSource != null && _appearanceSource != null && NuiItemIcons.ModelInputsBound;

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
        if (!_modelCapabilityRegistered)
        {
            RegisterCapability(ModelProvidersBound);
            _modelCapabilityRegistered = true;
        }
        // The active recorder or drag service already refreshes on Enabled.
        NuiKnobs.ModelView.Changed += Capabilities.Refresh;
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
        if (_sharedContext != 0) throw new InvalidOperationException("NUI model services still own the context.");
        ReleaseAreaViews();
        if (_s.Views.Count != 0) throw new InvalidOperationException("Live CX window model views at shutdown.");
        lock (_s.Jobs)
        {
            // The last view has been released. Queued names have no consumer.
            _s.Jobs.Clear();
            _s.JobN = 0;
        }
        NuiKnobs.ModelView.Changed -= Capabilities.Refresh;
        _s.CapSaid = false;
        _s.Log = null;
        _creatureSource = null;
        _appearanceSource = null;
        _openViewport = null;
    }
}
#endif
