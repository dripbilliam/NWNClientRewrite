using System.Buffers.Binary;
using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using CX.Alloy;
using CX.Framework;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// Drive the installed, muted decoder before any catalog, with the real
// window hooks. Only acknowledge a presented frame or an explicit skip.
internal static class MovieWindowCheck
{
    internal static void Run(string electron, string worker, string install, string root)
    {
        var frames = FrameRegistry.Global;
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("Missing Vulkan device.");
        if (!MovieService.StandaloneArmed || MovieService.StandaloneDraws != 0 ||
            frames.Names(FramePhase.PrePresent).Count(s => s == "Movie.frame") != 1 ||
            frames.Names(FramePhase.PostPresent).Count(s => s == "Movie.onscreen") != 1)
            throw new InvalidDataException("Missing native movie service.");
        using var window = new SecondaryWindow(640, 400);
        window.Attach(vk, hidden: true);
        PresentTarget.Ensure(640, 400);
        WindowInputs.PublishViewport(1, 0);
        string[] clips = ["wotclogo", "beamdog", "biowarelogo", "nwnintro"];
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        string token = Convert.ToHexString(RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();
        // verify-audio places a zero-gain output after the decoder's analyser.
        var start = new ProcessStartInfo(electron)
        {
            UseShellExecute = false, CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden,
            ArgumentList = { worker, "--install=" + install, "--runtime-home=" + Path.Combine(root, "decoder"),
                "--transport-port=" + ((IPEndPoint)listener.LocalEndpoint).Port, "--transport-token=" + token,
                "--volume=1", "--verify-audio=true", "--clips=" + string.Join(',', clips) }
        };
        start.Environment.Remove("ELECTRON_RUN_AS_NODE");
        using var decoder = Process.Start(start) ?? throw new IOException("Movie decoder did not start.");
        int index = 0, displayW = 0, displayH = 0, drawn = 0;
        bool audio = false, cancelled = false;
        try
        {
            using var client = listener.AcceptTcpClientAsync().WaitAsync(TimeSpan.FromSeconds(20)).GetAwaiter().GetResult();
            using var stream = client.GetStream();
            stream.ReadTimeout = 15000;
            byte[] proof = new byte[64];
            stream.ReadExactly(proof);
            if (Encoding.ASCII.GetString(proof) != token) throw new InvalidDataException("Unexpected decoder.");
            using var input = new BinaryReader(stream);
            while (true)
            {
                int length = input.ReadInt32();
                if (length is < 1 or > 16777216) throw new InvalidDataException("Invalid movie packet.");
                int kind = input.ReadByte();
                if (kind == 3 && length == 1) break;
                byte[] data = input.ReadBytes(length - 1);
                if (data.Length != length - 1 || index >= clips.Length || !window.Poll())
                    throw new InvalidDataException("Truncated movie or closed window.");
                if (kind == 2)
                {
                    using var message = JsonDocument.Parse(data);
                    var e = message.RootElement;
                    if (e.GetProperty("name").GetString() != clips[index]) throw new InvalidDataException("Movie order.");
                    switch (e.GetProperty("event").GetString())
                    {
                        case "loading": break;
                        case "playing":
                            displayW = e.GetProperty("width").GetInt32();
                            displayH = e.GetProperty("height").GetInt32();
                            break;
                        case "clip-ended":
                            audio |= e.GetProperty("maxPcm").GetDouble() > 0;
                            string? outcome = e.GetProperty("outcome").GetString();
                            if (drawn == 0 || outcome != (index == 1 ? "ended" : "skipped") ||
                                e.GetProperty("rowWidth").GetInt32() != MovieFrame.StandaloneRows.Width ||
                                e.GetProperty("rowHeight").GetInt32() != MovieFrame.StandaloneRows.Height)
                                throw new InvalidDataException("Incomplete decoder playback.");
                            int count = MovieService.StandaloneDraws;
                            MovieService.ReleaseStandalone();
                            if (!MovieService.StandaloneArmed || MovieService.StandaloneDraws != count ||
                                MovieService.StandalonePending || MovieService.OnScreen ||
                                MovieService.StandaloneImage || MovieFrame.StandaloneRows.Ok)
                                throw new InvalidDataException("Movie retained or lost registration.");
                            Console.WriteLine($"CX movie {clips[index]} display={displayW}x{displayH} outcome={outcome} released=true");
                            ++index;
                            displayW = displayH = drawn = 0;
                            break;
                        default: throw new InvalidDataException("Movie decoder failed.");
                    }
                    continue;
                }
                if (kind != 1 || displayW <= 0 || displayH <= 0) throw new InvalidDataException("Unexpected movie rows.");
                int w = BinaryPrimitives.ReadUInt16LittleEndian(data);
                int h = BinaryPrimitives.ReadUInt16LittleEndian(data.AsSpan(2));
                var rgba = data.AsSpan(4);
                if (index == 0 && drawn == 0)
                {
                    if ((w, h, displayW, displayH) != (720, 480, 720, 540))
                        throw new InvalidDataException("Expected installed anamorphic movie.");
                    try { MovieService.ShowStandalone(rgba[..^1], w, h, displayW, displayH); throw new InvalidDataException("Short rows."); }
                    catch (ArgumentException) { }
                    try { MovieService.ShowStandalone(rgba, w, h, 0, displayH); throw new InvalidDataException("Missing display."); }
                    catch (ArgumentException) { }
                    if (MovieService.StandalonePending || MovieService.OnScreen) throw new InvalidDataException("Stale movie.");
                }
                int before = MovieService.StandaloneDraws;
                long presents = vk.Presents;
                bool cancel = index == 3 && drawn >= 24;
                if (!cancel) frames.Run(FramePhase.Start);
                MovieService.ShowStandalone(rgba, w, h, displayW, displayH);
                if (!MovieService.StandalonePending || !MovieService.OnScreen)
                    throw new InvalidDataException("Missing native movie coverage.");
                if (drawn == 0)
                {
                    try { MovieService.ShowStandalone(rgba, w, h, displayW, displayH); throw new InvalidDataException("Duplicate show."); }
                    catch (InvalidOperationException) { }
                }
                if (cancel) cancelled = true;
                else
                {
                    frames.Run(FramePhase.PrePresent);
                    if (MovieService.StandalonePending || !MovieService.StandaloneImage ||
                        MovieService.StandaloneDraws != before + 1 || vk.ScreenNow.IsNull ||
                        !ScreenOwner.Present(window.Handle) || vk.Presents != presents + 1 || vk.Faults != 0)
                        throw new InvalidDataException("CX movie presentation failed. " + vk.LastFault);
                    frames.Run(FramePhase.PostPresent);
                    if (vk.HostFrameHeld || !MovieService.OnScreen) throw new InvalidDataException("CX movie lost coverage.");
                    ++drawn;
                }
                if (cancel || (index is 0 or 2 && drawn == 2)) stream.WriteByte((byte)'s');
                stream.WriteByte((byte)'a');
            }
        }
        finally
        {
            MovieService.ReleaseStandalone(shutdown: true);
            if (!decoder.WaitForExit(10000)) throw new TimeoutException("Movie worker did not close.");
        }
        if (decoder.ExitCode != 0 || index != clips.Length || !audio || !cancelled ||
            MovieService.StandaloneArmed || MovieService.OnScreen || MovieService.StandaloneDraws != 0)
            throw new InvalidDataException($"Movie exit={decoder.ExitCode} clips={index} audio={audio} cancelled={cancelled} " +
                $"armed={MovieService.StandaloneArmed} screen={MovieService.OnScreen} draws={MovieService.StandaloneDraws}.");
        Console.WriteLine("CX movie decoder=closed audio=decoded,muted cancel=withdrawn native=retired");
    }
}
