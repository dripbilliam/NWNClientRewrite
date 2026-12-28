using CX.Alloy;
using CX.Framework;
using CX.Services.Hotkeys;

namespace NWNAnalog.Upgrade;

internal static class LoginCheck
{
    private static void Require(bool valid, string step)
    {
        if (!valid) throw new InvalidDataException("CX login check failed at " + step);
    }

    private static bool Refused(Action action)
    {
        try { action(); return false; }
        catch (InvalidOperationException error)
        {
            if (error.ToString().Contains("private detail", StringComparison.Ordinal))
                throw new InvalidDataException("Login exception exposed the callback.");
            return true;
        }
    }

    // Use the same server window owner as OpenDevice. Keep only capability
    // properties from the installed check, never the contact or any token.
    internal static void Nui(string child)
    {
        var batches = new List<KeyValuePair<string, int>[]>();
        var sent = new List<KeyValuePair<string, int>>();
        void Batch(int card, bool login)
        {
            Require(sent.Select(p => p.Key).Distinct().Count() == sent.Count &&
                sent.Count > 2 && sent[0].Key == (login ? "CX_ENABLED" : "cx_version") &&
                sent[login ? 1 : 0].Equals(new KeyValuePair<string, int>("cx_version", 18006)) &&
                sent.Contains(new("cx_cap_card", card)) && sent.Contains(new("cx_cap_modelview", 9)),
                "NUI login or refresh");
            batches.Add(sent.ToArray());
            sent.Clear();
        }
        try
        {
            HotkeyHandshakeService.AcceptStandalone((key, value) => sent.Add(new(key, value)), (_, _) => { });
            Batch(10, true);
            Require(HotkeyServerLinkService.ReceiveStandalone("P6Gnui.cards=0"u8), "card hold");
            Batch(0, false);
            Require(HotkeyServerLinkService.ReceiveStandalone("P6Gnui.cards="u8), "card release");
            Batch(10, false);
        }
        finally { HotkeyHandshakeService.StopStandalone(); }
        Capabilities.Refresh();
        Require(sent.Count == 0, "detached NUI output");
        File.WriteAllBytes(child + ".login.json", System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(batches));
        Console.WriteLine($"CX login NUI properties={batches[0].Length} card=10,0,10 modelview=9 detach=silent");
    }

    internal static void Run(ExtenderLog log, bool installed)
    {
        var properties = new List<(string Name, int Value)>();
        int contacts = 0;
        void Property(string key, int value) => properties.Add((key, value));
        void Contact(byte minor, string text)
        {
            Require(minor == HotkeyProtocol.AbuseContactMinor && text == HotkeyProtocol.AbuseContact &&
                properties.SequenceEqual(Expected()), "contact order");
            ++contacts;
        }
        static IEnumerable<(string, int)> Expected() =>
            Capabilities.Collect(Product.Version).Prepend(("CX_ENABLED", 1));
        static bool Feed(ReadOnlySpan<byte> bytes) => HotkeyServerLinkService.ReceiveStandalone(bytes);
        void Accept() => HotkeyHandshakeService.AcceptStandalone(Property, Contact);
        void CheckDetached()
        {
            int count = properties.Count;
            Capabilities.Refresh();
            Require(!Capabilities.Tell(SkyEngine.ReportProperty, 7) && properties.Count == count, "retired outputs");
        }
        void Close()
        {
            HotkeyHandshakeService.StopStandalone();
            CheckDetached();
        }
        Require(Refused(Accept) && Capabilities.PackVersion(Product.Version) == 18006, "unattached or wrong build");
        HotkeyServerLinkService.StartStandalone(log, (_, _) => throw new InvalidDataException("Unexpected UI event."));
        try
        {
            if (!installed)
            {
                Require(Refused(() => HotkeyHandshakeService.AcceptStandalone(
                    (_, _) => throw new InvalidOperationException("private detail"), Contact)), "property failure");
                CheckDetached();
                Require(Refused(() => HotkeyHandshakeService.AcceptStandalone(Property,
                    (_, _) => throw new InvalidOperationException("private detail"))) &&
                    properties.SequenceEqual(Expected()), "contact failure");
                CheckDetached();
                properties.Clear();
                Require(Feed("P6Gfree.enabled=0"u8) && ServerPolicy.Count == 1, "initial restriction");
            }
            int serial = ServerPolicy.Session;
            Accept();
            Require(ServerPolicy.Session == serial + 1 && ServerPolicy.Count == 0 &&
                properties.SequenceEqual(Expected()) && properties[1] == ("cx_version", 18006) &&
                contacts == (HotkeyProtocol.AbuseContact.Length == 0 ? 0 : 1) &&
                HotkeyStore.Armed.Count == 0 && HotkeyStore.Consented.Count == 0, "native acceptance");
            Require(Refused(Accept), "duplicate");
            bool rejected = false;
            var thread = new Thread(() => rejected = Refused(HotkeyHandshakeService.StopStandalone));
            thread.Start();
            thread.Join();
            Require(rejected, "thread");

            if (installed)
            {
                Console.WriteLine($"CX login installed sky={properties.Count(p => p.Name == "cx_cap_sky")} lut={properties.Count(p => p.Name == "cx_cap_lut")} version={properties[1].Value}");
                Require(properties.Contains(("cx_cap_sky", SkyEngine.CapVersion)) && properties.Contains(("cx_cap_lut", 1)),
                    "installed sky and LUT");
                properties.Clear();
                Require(Feed("P6Gsky.report=7"u8) && properties.Count == 4 &&
                    properties[0].Name == SkyEngine.StateProperty && properties[0].Value is >= 1 and <= 4 &&
                    properties[1].Name == SkyEngine.RefusedProperty && properties[1].Value >= 0 &&
                    properties[2].Name == SkyEngine.HeldProperty && properties[2].Value >= 0 &&
                    properties[3] == (SkyEngine.ReportProperty, 7), "original sky report");
                properties.Clear();
                Require(Feed("P6Glut.enabled=0"u8) && Lut.Enabled.Enforced && !Lut.Enabled.V &&
                    properties.Count(p => p == ("cx_cap_lut", 0)) == 1, "withdrawn grading");
                properties.Clear();
                Require(Feed("P6Glut.enabled="u8) && !Lut.Enabled.Enforced && Lut.Enabled.V &&
                    properties.Count(p => p == ("cx_cap_lut", 1)) == 1, "restored grading");
                Console.WriteLine("CX login sky=reported fields=4 lut=withdrawn,restored session=once");
            }

            Close();
            if (!installed)
            {
                properties.Clear();
                contacts = 0;
                Accept();
                Require(ServerPolicy.Session == serial + 2 && properties.SequenceEqual(Expected()), "readmission");
                Close();
                Console.WriteLine("CX login failures=property,contact refresh=detached tell=detached duplicate=refused thread=refused readmission=clean");
            }
        }
        finally
        {
            try { HotkeyHandshakeService.StopStandalone(); }
            finally { HotkeyServerLinkService.StopStandalone(); }
        }
        CheckDetached();
    }
}