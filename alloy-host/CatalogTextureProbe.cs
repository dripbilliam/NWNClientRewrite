namespace CX.Alloy.Db;

#if NWNANALOG_STANDALONE
// Reject just one native input in the headless catalog check. SessionCatalog
// must latch the failure before CX can reach another table or file.
internal sealed unsafe partial class SessionCatalog
{
    [ThreadStatic] internal static int RejectedLookups;

    internal SessionCatalog RejectTextureLookup(bool table)
    {
        RejectedLookups = 0;
        return table ? new SessionCatalog(_read, &RejectTable, _locate, _file, _names)
                     : new SessionCatalog(_read, _kind, _locate, &RejectFile, _names);
    }

    [System.Runtime.InteropServices.UnmanagedCallersOnly]
    private static int RejectTable(byte* name, int type)
    {
        ++RejectedLookups;
        return -1;
    }

    [System.Runtime.InteropServices.UnmanagedCallersOnly]
    private static int RejectFile(byte* name, int type, TextureFile* file, byte* path, int capacity)
    {
        ++RejectedLookups;
        return -1;
    }
}
#endif

internal static unsafe partial class TexRegistry
{
    // Observe the production worker's result in place before any upload.
    // CX alone consumes and recycles it after the headless fixture retires.
    internal static void CheckCatalogTextures()
    {
        CheckCatalogQueuesIdle();
        try
        {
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
            // A real miss gives the caller a final answer it can release. The
            // environment map acquires Auto, while raster-only owners ask for Plain.
            foreach (var kind in new[] { TexKind.Auto, TexKind.Plain })
            {
                TexId missing = Acquire("auditnone", kind);
                try
                {
                    if (!Valid(missing) || StateOf(missing) != TexState.Failed || !Final(missing) ||
                        TryDrawable(missing, out _, out _))
                        throw new InvalidOperationException($"Missing {kind} raster did not reach CX's final failed state.");
                    CheckCatalogQueuesIdle();
                }
                finally { Release(missing); }
                if (Valid(missing))
                    throw new InvalidOperationException("CX retained a failed texture after its last release.");
            }
            CheckCatalogFailure();
            CheckCatalogTexture("nwa_pltprobe", malformed: false);
            CheckCatalogTexture("auditpixel", malformed: false);
            CheckCatalogTexture("auditnogrid", malformed: true);
            CheckCatalogTexture("auditrgb", malformed: true);
            CheckRecipeOwners();
            CheckCatalogTexture("auditgrid", malformed: false);
            lock (_gate)
                if (_pool.Any(HasCatalogPayload))
                    throw new InvalidOperationException("Recycled catalog job kept its payload.");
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

    // Inspect the upload before CX files its receipt. The check never takes the
    // job or receipt out of the registry.
    internal static (uint Name, ulong Handle, long Bytes) PendingCatalogUpload(TexId expected)
    {
        lock (_gate)
        {
            if (_landed.Count != 1 || !_landed.TryPeek(out var receipt) ||
                receipt.Id != expected || receipt.Why != null || receipt.Preview ||
                receipt.Name == 0 || receipt.Handle == 0 || receipt.Bytes <= 0)
                throw new InvalidOperationException("Expected one unfiled CX Vulkan upload.");
            return (receipt.Name, receipt.Handle, receipt.Bytes);
        }
    }

    // Detached slots are deliberately hidden from the new catalog's lookup.
    // A held slot must stop teardown before a late result can reach it.
    private static void CheckDetachedOwner(TexId previous)
    {
        var held = Acquire("auditpixel", TexKind.Plain, priority: true);
        try
        {
            if (!Valid(held) || held == previous)
                throw new InvalidOperationException($"Expected a fresh auditpixel slot, old={previous}, new={held}.");
            // The worker can apply auditpixel.txi (clamp 1) between a read and a
            // request. Establish an explicit override first, even if it matches
            // the file. The second request must change it and queue a sampler.
            RequestSampler(held, true, null, null);
            if (!Clamps(held) || !RequestSampler(held, false, null, null) || Clamps(held))
                throw new InvalidOperationException($"Sampler change refused for {held}.");
            var edge = ModuleEdge();
            int pending = InFlight;
            if (edge.Detached != 1 || !Valid(held) || pending != 1)
                throw new InvalidOperationException($"Expected one detached texture with a pending decode. " +
                    $"Held={held} valid={Valid(held)} state={StateOf(held)} edge={edge} pending={pending} fast={FastInFlight}.");
            try
            {
                NWNAnalog.AlloyHost.TextureRetirement.Complete();
                throw new InvalidOperationException("A detached owner passed retirement.");
            }
            catch (InvalidOperationException error) when (error.Message.Contains("Texture auditpixel still held", StringComparison.Ordinal)) { }
            if (!Valid(held) || InFlight != 1 || StateOf(held) != TexState.Loading)
                throw new InvalidOperationException("Teardown consumed a held texture's job.");
        }
        finally { Release(held); }
        NWNAnalog.AlloyHost.TextureRetirement.Complete();
        CheckCatalogQueuesIdle();
        if (Valid(held)) throw new InvalidOperationException("Last owner did not retire the detached texture.");
        lock (_lock)
            if (_samplerQ.Count != 0 || _graveyard.Count != 0 || _dyingHandles.Count != 0)
                throw new InvalidOperationException("CX retained retired sampler or handle work.");
    }

    // Leave both an unfiled failure and a full batch of jobs. Even a very
    // fast worker leaves completed results charged against MaxPending.
    private static void CheckCatalogMidLoadRetirement()
    {
        CheckCatalogQueuesIdle();
        if (SessionSource == null) throw new InvalidOperationException("The catalog probe needs a source.");
        var ids = new TexId[MaxPending + 9];
        TexId corrupt = Acquire("auditrgb", TexKind.Plain, priority: false);
        try
        {
            // Only a failed decode can go through production Drain without
            // a GPU. Leave the real failure receipt unfiled during retirement.
            long deadline = Environment.TickCount64 + 5000;
            while (true)
            {
                lock (_gate)
                {
                    if (_out.TryPeek(out var failed))
                    {
                        if (failed.Id != corrupt || failed.Why == null)
                            throw new InvalidOperationException("Expected a rejected catalog TGA.");
                        break;
                    }
                }
                if (Environment.TickCount64 >= deadline)
                    throw new TimeoutException("CX did not return a rejected TGA.");
                Thread.Sleep(1);
            }
            Drain();
            for (int cell = 0; cell < ids.Length; cell++)
                ids[cell] = Acquire("auditpixel", TexKind.Plain, cell, priority: false);
            lock (_gate)
                if (_pending != MaxPending || _waiting.Count != ids.Length - MaxPending || _landed.Count != 1)
                    throw new InvalidOperationException("The catalog check did not reach the texture queue limit.");
        }
        finally
        {
            Release(corrupt);
            foreach (TexId id in ids)
                if (!id.IsNull) Release(id);
            var edge = ModuleEdge();
            NWNAnalog.AlloyHost.TextureRetirement.Complete();
            if (edge.Detached != 0)
                throw new InvalidOperationException("Mid-load retirement left a referenced texture.");
        }
        CheckCatalogQueuesIdle();
        CheckDetachedOwner(ids[0]);
        foreach (TexId id in ids)
            if (Valid(id)) throw new InvalidOperationException("A retired texture retained its old ID.");
        lock (_gate)
            foreach (Job job in _pool)
                if (HasCatalogPayload(job))
                    throw new InvalidOperationException("CX retained a retired texture payload.");
    }

    private static bool HasCatalogPayload(Job job) =>
#if !NWNANALOG_STANDALONE
        job.CatalogBytes != null ||
#endif
        job.Data != null || job.Pixels != null || job.Ripple != null;

#if !NWNANALOG_STANDALONE
    private sealed class BrokenSource(IResourceSource source, bool failLookup) : IResourceSource
    {
        internal int Attempts;

        public int StorageKind(string name, ushort type)
        {
            if (failLookup) { ++Attempts; throw new IOException("lookup failure"); }
            return source.StorageKind(name, type);
        }

        public byte[]? Read(string name, ushort type)
        {
            if (type == TgaResType || Attempts > 0) { ++Attempts; throw new IOException("read failure"); }
            return source.Read(name, type);
        }
    }

#endif

    private static void CheckCatalogFailure()
    {
        var source = SessionSource ?? throw new InvalidOperationException("No test catalog.");
        foreach (bool lookup in new[] { true, false })
        {
#if NWNANALOG_STANDALONE
            using var broken = ((SessionCatalog)source).RejectTextureLookup(lookup);
#else
            var broken = new BrokenSource(source, lookup);
#endif
            SessionSource = broken;
            TexId id = default;
            try
            {
                id = Acquire("auditpixel", TexKind.Plain);
                try
                {
                    OwnersReady();
                    throw new InvalidOperationException("Catalog I/O error accepted as a miss.");
                }
#if NWNANALOG_STANDALONE
                catch (InvalidDataException error) when (error.InnerException is InvalidDataException cause &&
                    cause.Message.StartsWith(lookup ? "Cannot query auditpixel:" : "Cannot locate auditpixel:", StringComparison.Ordinal)) { }
                int attempts = SessionCatalog.RejectedLookups;
#else
                catch (InvalidDataException error) when (error.InnerException is IOException) { }
                int attempts = broken.Attempts;
#endif
                if (attempts != 1 || !Valid(id) || !Final(id) || TryDrawable(id, out _, out _))
                    throw new InvalidOperationException("CX lost the failing reference or tried another resource.");
            }
            finally
            {
                if (!id.IsNull) Release(id);
                SessionSource = source;
            }
            CheckCatalogAccess();
            CheckCatalogQueuesIdle();
            if (Valid(id) || CountOwners().References != 0)
                throw new InvalidOperationException("CX kept a broken catalog owner.");
        }
    }

    private static void CheckCatalogQueuesIdle()
    {
        lock (_gate)
            if (_pending != 0 || _fastPending != 0 || _waiting.Count != 0 || _landed.Count != 0 ||
                _in.Count != 0 || _out.Count != 0 || _inFast.Count != 0 || _outFast.Count != 0 || _outFastState.Bytes != 0)
                throw new InvalidOperationException("CX texture jobs remain at the catalog boundary.");
    }

    // A reset is re-offered by Tick with CX's own priority, as are recipe
    // requests. Either queue can return a full image without a preview tail.
    private static Job PeekCatalogResult(string name)
    {
        long deadline = Environment.TickCount64 + 5000;
        while (true)
        {
            lock (_gate)
            {
                // Only this thread can Drain. Workers append while the head is observed.
                if (_outFast.TryPeek(out var fast)) return fast;
                if (_out.TryPeek(out var full)) return full;
                if (_pending == 0 && _fastPending == 0)
                    throw new InvalidOperationException($"No CX texture job queued for {name}.");
            }
            if (Environment.TickCount64 >= deadline)
                throw new TimeoutException($"CX texture worker did not return {name}.");
            Thread.Sleep(1);
        }
    }

    private static void CheckCatalogTexture(string name, bool malformed)
    {
        TexId id = Acquire(name, TexKind.Auto, priority: false);
        if (id.IsNull) throw new InvalidDataException($"CX refused the catalog texture {name}.");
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
            Job job = PeekCatalogResult(name);
            lock (_lock)
                if (job.Id != id || job.Resref != name || !CurrentImage(id, job.Revision))
                    throw new InvalidDataException($"Stale CX texture result for {name}.");
#if NWNANALOG_STANDALONE
            // CX workers own their physical source location and the decoded payload.
            if (job.Loc.IsNull)
                throw new InvalidOperationException($"Missing CX worker location for {name}.");
            ushort sourceType = job.Loc.ResType;
#else
            if (job.CatalogBytes != null)
                throw new InvalidOperationException("The decoder retained the encoded catalog buffer.");
            int sourceType = job.CatalogType;
#endif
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
            if (job.Kind != TexKind.Plain || job.Tail)
                throw new InvalidDataException($"Unexpected CX texture kind or preview for {name}.");
            if (name == "auditnogrid")
            {
                // This cycle has no TGA. CX must try its one-byte DDS and
                // report a decode failure, distinct from a missing resource.
                if (sourceType != DdsResType || !job.Cycle || job.Fps != 5 || job.GridX != 2 || job.GridY != 1 ||
                    job.Why != "shorter than any header" || job.Data != null || job.Bytes != 0)
                    throw new InvalidDataException($"CX did not reject the cycle's short DDS: {job.Why}.");
                return;
            }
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
            if (!id.IsNull) Release(id);
            if (!Forget(name))
                throw new InvalidOperationException($"CX retained the last owner of {name}.");
            NWNAnalog.AlloyHost.TextureRetirement.Complete();
            CheckCatalogQueuesIdle();
        }
    }
}
