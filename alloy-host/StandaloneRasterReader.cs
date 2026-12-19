namespace CX.Alloy;

// Approved exception 15A, standalone host assembly only. There is no nwmain
// decoder or engine allocator here. Establish ownership before the first CX
// read, including palette loads and concurrent texture workers. Leave the
// original plugin's hook state (_armed) and PrepareTga implementation alone.
public sealed partial class RasterReader
{
    static RasterReader() => _own = true;
}
