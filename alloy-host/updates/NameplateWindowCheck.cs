using System.Text.Json;
using CX.Alloy.Db;
using NWNAnalog.AlloyHost;
using CX.Framework;
using CX.Services.Nameplate;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class NameplateWindowCheck
{
    private static int Advertised() =>
        Capabilities.Collect(Product.Version).Count(e => e.Name == "cx_cap_nameplate");

    internal static void Inactive()
    {
        if (NameplateService.StandaloneActive || NameplateService.StandaloneInput != null ||
            NameplateKnobs.G.Status != null || NameplateService.Suppressing || Advertised() != 0 ||
            RustHost.NameplateArmed() || RustHost.NameplateChatHooked())
            throw new InvalidDataException("Nameplate area or original hooks still active.");
    }

    private static PlateObject DisclosedActor(PlateInput input)
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_PLAYERS")!));
        var wizard = doc.RootElement.EnumerateArray().Single(p => p.TryGetProperty("cameraActor", out _));
        var row = wizard.GetProperty("cameraActor");
        var position = row.GetProperty("position");
        var actor = new PlateObject
        {
            Id = row.GetProperty("id").GetUInt32(), Type = row.GetProperty("kind").GetByte(),
            NativeLifetime = row.GetProperty("nativeLifetime").GetInt64(),
            KnownLifetime = row.GetProperty("clientKnownLifetime").GetInt64(),
            Area = wizard.GetProperty("targetMember").GetProperty("queue").GetProperty("withdrawn").GetProperty("playerAreaId").GetUInt32(),
            Position = new(position.GetProperty("x").GetSingle(), position.GetProperty("y").GetSingle(), position.GetProperty("z").GetSingle()),
            Name = ChatConnection.ByteText(wizard.GetProperty("name").GetString()!)
        };
        if (actor.Id != wizard.GetProperty("facts").GetProperty("playerOid").GetUInt32() ||
            actor.Type != NameplateNative.TypeCreature || actor.Name.Length == 0 ||
            actor.NativeLifetime <= 0 || actor.KnownLifetime <= 0 || actor.Area == 0)
            throw new InvalidDataException("Missing installed nameplate actor.");
        input.Area = actor.Area;
        input.Objects.Add(actor.Id, actor);
        return actor;
    }

    private static void CheckOriginal(PlateInput input, PlateObject actor)
    {
        if (actor.Identity.Resolve(input) != actor || NameplateService.StandaloneInput != input)
            throw new InvalidDataException("Nameplate actor or session missing.");
        var table = new PlateTable();
        var pointer = NameplateNative.GameObject(actor.Id);
        table.Note(pointer, actor.Type);
        table.Refresh(Environment.TickCount64, 0, NameplateKnobs.Anim.V, NameplateKnobs.MaxDist.V,
            NameplateKnobs.FadeDist.V, NameplateKnobs.Queue.V, TextRig.ViewportW, TextRig.ViewportH);
        if (NameplateNative.Ready || pointer != 0 || table.Entries.Any(e => e.Used) || table.VisibleCount != 0)
            throw new InvalidDataException("Recheck original nameplate object access.");
        Console.WriteLine($"CX nameplate original id={actor.Id} lifetime={actor.NativeLifetime}/{actor.KnownLifetime} ready=0 object=absent used=0 visible=0");
    }

    internal static void Run(ExtenderLog log, DbId camera, DbId scene, Action present)
    {
        Inactive();
        if (!GameGate.InModule || !TextRig.Ready || NameplateKnobs.Enabled.Enforced || !NameplateKnobs.Enabled.V ||
            !SceneDb.Cameras.Valid(camera) || SceneDb.CamScene[camera.Index] != scene)
            throw new InvalidDataException("Missing installed nameplate area.");
        var before = UiHost.Windows.ToArray();
        var input = new PlateInput { Camera = camera };
        var actor = DisclosedActor(input);
        try
        {
            NameplateService.InstallStandalone(log, new PlateInput { Area = scene.Value });
            throw new InvalidDataException("Nameplate admission without camera.");
        }
        catch (InvalidOperationException e) when (e.Message == "Missing nameplate area, camera or UI.") { }
        Inactive();

        int generation = RustHost.BandWordsGeneration();
        NameplateService.InstallStandalone(log, input);
        try
        {
            try
            {
                NameplateService.InstallStandalone(log, input);
                throw new InvalidDataException("Duplicate nameplate admission.");
            }
            catch (InvalidOperationException e) when (e.Message == "An area already owns nameplates.") { }
            var window = UiHost.Windows.Except(before).Single();
            if (window.Focusable || window.Layer != UiLayer.UnderGui || window.HitTestOverride != null ||
                window.DrawContent == null || window.OnMouseButton == null ||
                !ReferenceEquals(NameplateService.StandaloneInput, input) || NameplateKnobs.G.Status == null ||
                !NameplateService.Suppressing || Advertised() != 1)
                throw new InvalidDataException("CX nameplate window or initial master edge missing.");
            present();
            if (RustHost.BandWordsGeneration() != generation + 1)
                throw new InvalidDataException("CX missed the module edge in the nameplate draw.");
            CheckOriginal(input, actor);
            if (!NameplateKnobs.Enabled.Enforce("0"))
                throw new InvalidDataException("Nameplate disable policy refused.");
            try
            {
                present();
                if (NameplateService.Suppressing || Advertised() != 0 || !NameplateService.StandaloneActive)
                    throw new InvalidDataException("Nameplate window lost the disabled master edge.");
            }
            finally { NameplateKnobs.Enabled.Release(); }
            present();
            if (!NameplateService.Suppressing || Advertised() != 1 || !UiHost.Windows.Contains(window) ||
                RustHost.NameplateArmed() || RustHost.NameplateChatHooked())
                throw new InvalidDataException("CX did not restore the area nameplate source.");
        }
        finally { NameplateService.ReleaseStandalone(); }
        NameplateService.ReleaseStandalone();
        Inactive();
        if (!UiHost.Windows.SequenceEqual(before))
            throw new InvalidDataException("Nameplate window retained after area release.");
        Console.WriteLine("CX nameplate area window=UnderGui camera=required duplicate=refused master=on-off-on capability=1-0-1 hooks=off release=clean");
    }
}
