namespace CX.Alloy.Db;

// Exists only in the installed session check. Account for CX IconFrames
// reads separately from texture uploads, which use the file-source path.
internal sealed unsafe partial class SessionCatalog
{
    internal readonly List<string> FrameReads = [];
    internal int VerifiedFrameReads { get; private set; }

    partial void ObserveRaster(string name) => FrameReads.Add(name);

    internal void VerifyShortcutFrames(IEnumerable<string> expected)
    {
        var names = new HashSet<string>(expected, StringComparer.OrdinalIgnoreCase);
        Console.WriteLine($"CX shortcut frame reads={string.Join(',', FrameReads)}");
        if (names.Contains("solid_noise") || names.Count != FrameReads.Count || !names.SetEquals(FrameReads))
            throw new InvalidDataException("Unexpected resource read while framing quickbar items.");
        VerifiedFrameReads += FrameReads.Count;
        FrameReads.Clear();
    }
}