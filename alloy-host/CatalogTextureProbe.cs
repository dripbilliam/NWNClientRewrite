namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    // Run only with the headless catalog fixture. Consume the production worker's
    // result at the same queue boundary as Drain, before any upload or publication.
    internal static void CheckCatalogTextures()
    {
        CheckCatalogQueuesIdle();
        try
        {
            long loaded = PltPalettes.Loads;
            PltPalettes.LoadDefaults();
            if (PltPalettes.Loads != loaded + PltPalettes.Slots)
                throw new InvalidOperationException("CX did not read every catalog palette.");
            for (int bank = 0; bank < PltPalettes.Slots; ++bank)
            {
                int first = bank * PltPalettes.RowsPerSlot;
                var slot = PltPalettes.Master.Slice(first * PltPalettes.RowBytes);
                if (!slot[..4].SequenceEqual(new byte[] { 1, (byte)bank, 0, 128 }) ||
                    !slot.Slice(2 * PltPalettes.RowBytes - 4, 4).SequenceEqual(new byte[] { 0, (byte)bank, 255, 255 }) ||
                    !PltPalettes.GradedRows[first] || PltPalettes.GradedRows[first + 1] ||
                    slot.Slice(2 * PltPalettes.RowBytes, PltPalettes.RowBytes).ContainsAnyExcept((byte)0))
                    throw new InvalidOperationException($"Wrong CX palette orientation, grading or padding in bank {bank}.");
            }
            // The first read can fail before Acquire returns its reference.
            try
            {
                var missing = Acquire("auditnone", TexKind.Plain);
                Release(missing);
                throw new InvalidOperationException("CX accepted an absent raster.");
            }
            catch (FileNotFoundException) { }
            try
            {
                var missing = Acquire("auditnogrid");
                Release(missing);
                throw new InvalidOperationException("A compressed sheet replaced an absent cycle TGA.");
            }
            catch (FileNotFoundException) { }
            CheckCatalogQueuesIdle();
            PltPalettes.Create();
            CheckCatalogTexture("nwa_pltprobe", malformed: false);
            if (!Forget("nwa_pltprobe"))
                throw new InvalidOperationException("CX item retained a palette reference after retirement.");
            CheckCatalogTexture("auditpixel", malformed: false);
            CheckCatalogTexture("auditgrid", malformed: false);
            CheckCatalogTexture("auditrgb", malformed: true);
            CheckRecipeOwners();
        }
        finally
        {
            // No GPU images were published. Retire the loading slots before
            // another catalog can acquire the same names.
            if (ModuleEdge().Detached != 0)
                throw new InvalidOperationException("CX catalog check left a referenced texture.");
        }
        CheckCatalogQueuesIdle();
        CheckCatalogMidLoadRetirement();
    }

    private static void CheckCatalogQueuesIdle()
    {
        lock (_gate)
            if (_pending != 0 || _fastPending != 0 || _waiting.Count != 0 || _landed.Count != 0 ||
                _in.Count != 0 || _out.Count != 0 || _inFast.Count != 0 || _outFast.Count != 0)
                throw new InvalidOperationException("CX texture jobs remain at the catalog boundary.");
    }

    private static void CheckCatalogTexture(string name, bool malformed)
    {
        TexId id = Acquire(name, TexKind.Auto, priority: false);
        if (id.IsNull) throw new InvalidDataException($"CX refused the catalog texture {name}.");
        Job? job = null;
        try
        {
            long deadline = Environment.TickCount64 + 5000;
            if (!malformed)
            {
                // Reset before the first upload. The old worker can finish
                // either side of the reset but must never publish its image.
                uint first;
                lock (_lock) first = cxrs_tex_slot_revision(_tbl, id.Index);
                QueueReset(name);
                QueueReset(name.ToUpperInvariant());
                FlushResets();
                lock (_lock)
                    if (CurrentImage(id, first) || _waiting.Count != 1)
                        throw new InvalidOperationException("CX reset left a stale image or duplicate requests.");
                while (true)
                {
                    lock (_gate) if (_out.Count != 0) break;
                    if (Environment.TickCount64 >= deadline)
                        throw new TimeoutException("CX worker did not complete the retired image.");
                    Thread.Sleep(1);
                }
                Drain();
                if (FastInFlight != 0 || InFlight != 1)
                    throw new InvalidOperationException("The stale image reached the upload receipts.");
                Tick();
            }
            while (job == null)
            {
                lock (_gate)
                {
                    if (_out.Count != 0)
                    {
                        job = _out.Dequeue();
                        _pending--;
                        break;
                    }
                    if (_pending == 0)
                        throw new InvalidOperationException($"No CX texture job queued for {name}.");
                }
                if (Environment.TickCount64 >= deadline)
                    throw new TimeoutException($"CX texture worker did not return {name}.");
                Thread.Sleep(1);
            }
            lock (_lock)
                if (job.Id != id || job.Resref != name || !CurrentImage(id, job.Revision))
                    throw new InvalidDataException($"Stale CX texture result for {name}.");
            if (job.CatalogBytes != null)
                throw new InvalidOperationException("The decoder retained the encoded catalog buffer.");
            if (name == "nwa_pltprobe")
            {
                if (job.Kind != TexKind.Plt || job.Why != null || job.Data == null || job.W != 1 || job.H != 1 ||
                    job.PltLayers != 1 << 3 || job.Data[0] != 30 || job.Data[1] != 3)
                    throw new InvalidDataException($"CX did not decode the item palette. {job.Why}");
                TexId palette = id;
                id = default; // The two-owner test releases the worker reference before either object.
                NWNAnalog.AlloyHost.SceneProbe.CheckCatalogItemPalette(palette);
                return;
            }
            if (job.Kind != TexKind.Plain || job.Fast || job.Tail)
                throw new InvalidDataException($"Unexpected CX texture kind or preview for {name}.");
            if (malformed)
            {
                if (job.Why != "3 bytes, shorter than the header" || job.Data != null || job.Bytes != 0)
                    throw new InvalidDataException($"CX did not reject the winning short TGA for {name}: {job.Why}.");
                return;
            }
            // CX expands ordinary RGB textures to RGBA and keeps cycle
            // sheets in the original three-channel raster.
            ReadOnlySpan<byte> expected = name == "auditgrid" ? [140, 70, 30] : [140, 70, 30, 255];
            if (job.Why != null || job.W != 1 || job.H != 1 || job.Levels != 1 || job.Compressed ||
                job.Channels != expected.Length || job.Bytes != expected.Length || job.Data == null ||
                !new ReadOnlySpan<byte>(job.Data, expected.Length).SequenceEqual(expected))
                throw new InvalidDataException($"Wrong CX worker pixels for {name}: {job.Why}.");
            if (name == "auditgrid")
            {
                if (!job.Cycle || job.Fps != 5 || job.GridX != 2 || job.GridY != 1 || job.FullW != 2 ||
                    job.Pixels == null || !job.Pixels.AsSpan().SequenceEqual(new byte[] { 140, 70, 30, 42, 23, 17 }))
                    throw new InvalidDataException("CX did not cut the authored TGA cycle.");
                return;
            }
            if (!job.Clamp || !job.Nearest || job.Mip)
                throw new InvalidDataException($"CX did not apply the sampler TXI for {name}.");
        }
        finally
        {
            if (job != null) Recycle(job);
            if (!id.IsNull) Release(id);
        }
    }
}
