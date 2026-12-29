using System.Text;
using System.Text.Json;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Graphics;

namespace NWNAnalog.Upgrade;

internal sealed class TilesetEnvironmentCheck
{
    private readonly string _input;
    private readonly string? _installed;
    private readonly bool _unresolved;

    internal TilesetEnvironmentCheck(bool reentry, string? drive)
    {
        var names = JsonSerializer.Deserialize<string[]>(
            Environment.GetEnvironmentVariable("NWNANALOG_CHECK_ENV_MAPS") ??
            throw new InvalidDataException("Missing installed SET inputs."));
        if (names is not [_, _] || names.Any(string.IsNullOrEmpty))
            throw new InvalidDataException("Missing installed SET name.");
        _installed = drive == null ? names[reentry ? 1 : 0] : null;
        _input = _installed ?? (drive == "strafe" ? "" : "absent_map_025");
        _unresolved = _installed == null && Environment.GetEnvironmentVariable("NWNANALOG_CHECK_NO_CHROME") == "1";
    }

    internal void Supply()
    {
        RequireEmpty();
        Reject("12345678901234567"u8);
        Reject("ab\0cd"u8);
        RequireEmpty();
        AlloyEnvMap.StandaloneTileSet(Encoding.ASCII.GetBytes(_input));
        if (!AlloyEnvMap.Describe().StartsWith("on, (none) loading,", StringComparison.Ordinal) ||
            AlloyEnvMap.Tid() != 0)
            throw new InvalidDataException("Adopted a SET before the first world view.");
    }

    private static void Reject(ReadOnlySpan<byte> invalid)
    {
        try { AlloyEnvMap.StandaloneTileSet(invalid); }
        catch (ArgumentException) { return; }
        throw new InvalidDataException("Accepted an invalid SET name.");
    }

    private string? _settled;
    private int _consecutive;

    internal void Observe()
    {
        string state = AlloyEnvMap.Describe();
        _consecutive = _settled == state ? _consecutive + 1 : 1;
        _settled = state;
    }

    internal void Presented()
    {
        string state = AlloyEnvMap.Describe();
        string expected = _installed ?? "chrome1 (fallback)";
        if (_unresolved) expected += " NOT RESOLVED";
        uint texture = (uint)AlloyEnvMap.Tid();
        var label = AlloyDevice.VulkanMade!.NamesOf(VkTextures.ResidentImage(texture))?.Label;
        bool image = _unresolved
            ? texture == 0 && label == null
            : texture != 0 && VkTextures.Resident(texture) &&
              string.Equals(label, $"tex {_installed ?? "chrome1"}", StringComparison.OrdinalIgnoreCase);
        if (!state.StartsWith($"on, {expected}, ", StringComparison.OrdinalIgnoreCase) ||
            _consecutive < 2 || _settled != state || state.Contains("FAILURES") != _unresolved ||
            HeldInputs.S.EnvMap != 0 || !image || (_installed != null && TexRegistry.Forget(_installed)))
            throw new InvalidDataException($"CX SET input '{_input}' gave {state}, texture={texture} '{label}', settled={_consecutive}.");
        Console.WriteLine($"CX tileset source='{_input}' texture={texture} label='{label}' stable=True {state}");
    }

    internal void Release(bool cancelled)
    {
        int frame = AlloyRenderer.FrameSeq;
        int before = AlloyEnvMap.Tid();
        AlloyEnvMap.DisconnectStandalone();
        RequireEmpty();
        if (frame != AlloyRenderer.FrameSeq || (before == 0) != (cancelled || _unresolved) ||
            (!cancelled && _installed != null && !TexRegistry.Forget(_installed)))
            throw new InvalidDataException($"Unexpected SET retirement for '{_input}', texture={before}.");
        Console.WriteLine($"CX tileset cancelled={cancelled} released=True frame=unchanged");
    }

    private static void RequireEmpty()
    {
        if (AlloyEnvMap.Tid() != 0 || HeldInputs.S.EnvMap != 0 || AlloyEnvMap.Describe() != "NONE (unarmed)")
            throw new InvalidDataException("CX retained the area environment map.");
    }

    internal static void Detached()
    {
        RequireEmpty();
        try { AlloyEnvMap.StandaloneTileSet("detached"u8); }
        catch (InvalidOperationException) { RequireEmpty(); return; }
        throw new InvalidDataException("Accepted a SET without its catalog.");
    }
}
