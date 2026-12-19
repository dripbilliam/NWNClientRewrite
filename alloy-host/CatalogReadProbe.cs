namespace CX.Alloy.Db;

internal sealed unsafe partial class SessionCatalog
{
    internal bool HasFixture(string name, ushort type) => Locate(name, type) > 0;

    // Independent fixture oracle for bytes (including deliberately invalid
    // model files). Even the test cannot take the old synchronous read path.
    internal byte[]? ReadFixture(string name, ushort type)
    {
        if (type is not (2002 or 2016)) throw new ArgumentOutOfRangeException(nameof(type));
        var job = new ReadJob(this, type);
        long stamp = Locate(name, type, job);
        if (stamp == 0) return null;
        if (stamp < 0) throw new InvalidDataException($"Could not queue {name}.");
        var (bytes, error) = job.Receipt.Task.WaitAsync(TimeSpan.FromSeconds(10)).GetAwaiter().GetResult();
        if (bytes == null || stamp != Locate(name, type))
            throw new InvalidDataException($"Cannot read fixture {name}. {error}");
        return bytes;
    }
}
