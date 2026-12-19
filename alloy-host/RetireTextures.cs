namespace CX.Alloy.Db;

internal static unsafe partial class TexRegistry
{
    // Called only after ModuleEdge, before admitting another area. Tick would
    // offer waiting slots against an unbound catalog. Do not start new loads.
    internal static void RetireCatalogTextures()
    {
        if (SessionSource != null)
            throw new InvalidOperationException("Cannot retire textures while the catalog is bound.");

        long deadline = Environment.TickCount64 + 10000;
        lock (_gate)
        {
            _waiting.Clear();
            _reminted.Clear();
            // Only jobs still in these queues belong to this thread. An active
            // decoder retains sole ownership until it queues the result.
            CancelJobs(_in, ref _pending);
            CancelJobs(_inFast, ref _fastPending);
            while (true)
            {
                CancelJobs(_out, ref _pending);
                CancelJobs(_outFast, ref _fastPending);
                _outFastState.Bytes = 0;
                if (_pending == 0 && _fastPending == 0) break;
                if (Environment.TickCount64 >= deadline)
                    throw new TimeoutException($"CX texture retirement stalled with {_pending} full and {_fastPending} preview jobs.");
                // CX workers do not signal when pushing a result. Release the
                // queue lock so the decoders can finish, then check again.
                Monitor.Wait(_gate, 1);
            }
        }

        lock (_lock)
        {
            // A still-held slot is detached at ModuleEdge and can retain its
            // generation until its final release. Never file or re-offer an
            // old receipt, even when the slot's revision still matches.
            lock (_gate)
            {
                while (_landed.TryDequeue(out var arrival))
                {
                    DropValue(arrival.Handle);
                    if (arrival.Name != 0) _graveyard.Enqueue(arrival.Name);
                }
            }
            while (_samplerQ.TryDequeue(out int slot)) _samplerWish[slot] = false;
            int high = cxrs_tex_high(_tbl);
            for (int i = 1; i < high; i++)
                if (_state[i] != TexState.Free && cxrs_tex_slot_detached(_tbl, i) != 0)
                    cxrs_tex_set_pend(_tbl, i, PendNone);
        }
        // CX owns handle retirement and deferred Vulkan image deletion.
        Drain();
        lock (_lock)
        {
            // Detached slots are absent from name lookup but can still leak
            // real owners. Include them in the module boundary assertion.
            for (int i = 1; i < _highCache; ++i)
                if (_state[i] != TexState.Free && cxrs_tex_slot_refs(_tbl, i) > 0)
                    throw new InvalidOperationException($"Texture {_resref[i]} still held after catalog retirement.");
        }
    }

    private static void CancelJobs(Queue<Job> queue, ref int pending)
    {
        while (queue.TryDequeue(out var job))
        {
            Recycle(job);
            --pending;
        }
    }

    // Leave both an unfiled failure and a full batch of jobs. Even a very
    // fast worker leaves completed results charged against MaxPending.
    internal static void CheckCatalogMidLoadRetirement()
    {
        CheckCatalogQueuesIdle();
        var source = SessionSource ?? throw new InvalidOperationException("The catalog probe needs a source.");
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
            SessionSource = null;
            try
            {
                var edge = ModuleEdge();
                RetireCatalogTextures();
                if (edge.Detached != 0)
                    throw new InvalidOperationException("Mid-load retirement left a referenced texture.");
            }
            finally { SessionSource = source; }
        }
        CheckCatalogQueuesIdle();
        foreach (TexId id in ids)
            if (Valid(id)) throw new InvalidOperationException("A retired texture retained its old ID.");
        lock (_gate)
            foreach (Job job in _pool)
                if (job.CatalogBytes != null || job.Data != null || job.Pixels != null || job.Ripple != null)
                    throw new InvalidOperationException("CX retained a retired texture payload.");
    }
}
