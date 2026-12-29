using CX.Services.Radial;
using CX.Services.Spellbook;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// Opt-in evidence only. No independent layout, lookups that load artwork,
// window callbacks or changes to the caster's prepared spell ledger.
internal static class SpellbookCheck
{
    private readonly record struct IconPoint(int x, int y, uint spell, string icon);
    private static readonly string[] TrialCommands =
        ["/qc", "/srad", "/settings", "/spellbook qckey Ctrl+J", "/spellbook radkey Ctrl+K"];

    internal static object? Capture(SpellbookInput input, SpellbookSnapshot snap)
    {
        if (Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_SPELLBOOK_CHECK") != "1" &&
            Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_OPTIONS_GEAR_CHECK") != "1") return null;
        var book = SpellbookService.StandaloneBook;
        int level = book.SelectedLevel;
        var slots = new List<object>();
        var known = new List<object>();
        var names = new Dictionary<uint, string>();
        foreach (var cv in snap.Classes)
        {
            for (int lv = 0; lv < cv.Memorized.Length; lv++)
                foreach (var slot in cv.Memorized[lv])
                    slots.Add(new
                    {
                        classIndex = cv.MultiClassIdx, level = lv, slot = slot.SlotIdx,
                        spell = slot.IsEmpty ? -1L : slot.SpellId, meta = slot.Meta,
                        domain = slot.IsDomain, ready = slot.Readied
                    });
            foreach (var row in cv.Known[level])
            {
#if NWNANALOG_STANDALONE
                string icon = SpellbookNative.GetSpellInfo(row.SpellId)?.Icon ??
                    throw new InvalidDataException($"Missing CX spell metadata for {row.SpellId}.");
#else
                string icon = input.Spells[row.SpellId].Icon;
#endif
                known.Add(new { classIndex = cv.MultiClassIdx, level, spell = row.SpellId, domain = row.IsDomain, icon });
                // The book visits every base-level row of its selected class
                // before clipping. Do not ask for another class's unheld icons.
                if (book.Open && level == 0 && snap.Classes.Count == 1 && SpellbookService.StandaloneDraws.Book > 0)
                    names[row.SpellId] = icon;
            }
        }
        var entries = new List<object>();
        foreach (var e in snap.ReadySpells)
        {
            names[e.SpellId] = e.Info.Icon;
            entries.Add(new
            {
                classIndex = e.MultiClassIdx, level = e.SpellLevel, spell = e.SpellId,
                domain = e.DomainLevel, meta = e.Meta, uses = e.UsesLeft, icon = e.Info.Icon,
                hostile = e.Info.Hostile, mask = e.Info.TargetType, child = e.Info.HasSubSpells
            });
        }
        var menu = SpellbookService.StandaloneContext;
        var points = new List<IconPoint>();
        if (!menu.Open && !SpellbookService.StandaloneRadial.Open && book.Open != SpellbookService.StandaloneQuickcast.Open)
        {
            // A shared texture cannot establish which of two different spells
            // was drawn. Preserve duplicate placements of the same spell.
            var byTexture = new Dictionary<uint, uint>();
            foreach (var (spell, icon) in names)
            {
                if (icon.Length == 0) continue;
#if NWNANALOG_STANDALONE
                uint texture = SpellbookService.ResidentSpellIcon(icon);
#else
                uint texture = (uint)RadialIcons.StandaloneTid(icon);
#endif
                if (texture != 0 && !byTexture.TryAdd(texture, spell)) byTexture[texture] = uint.MaxValue;
            }
            foreach (var layer in UiHost.Layers)
                foreach (var q in Quads(layer, UiDrawKind.Icon))
                    if (byTexture.TryGetValue(q.Texture, out uint spell) && spell != uint.MaxValue)
                        points.Add(new(q.X, q.Y, spell, names[spell]));
            points.Sort((a, b) => a.x != b.x ? a.x.CompareTo(b.x) : a.y.CompareTo(b.y));
        }
        return new
        {
            level, player = snap.PlayerOid, slots, entries, known, points, menu = Menu(menu),
            noTarget = snap.Target.Kind == SpellTargetKind.None && !snap.Target.Valid,
            testProfile = LiveArea.IsPrivateMenuTrial(), settings = SettingsPanel(), optionsGear = OptionsGear(),
            // CX resolves aliases and the live command gate without executing the command.
            localCommands = TrialCommands.Where(CX.Framework.CommandRegistry.Global.Knows).ToArray(),
            qcKey = SpellbookKnobs.QuickcastKey.V, radKey = SpellbookKnobs.RadialKey.V,
            book = new { x = book.X, y = book.Y, w = book.W, h = book.H }
        };
    }

    internal static object OptionsGear()
    {
        var (x, y, w, h) = UiHostService.GearRect;
        return new
        {
            active = LiveClient.FrameArea?.OptionsActive == true, shown = CX.Framework.GameGate.OptionsOpen,
            visible = UiHostService.GearVisible, hover = UiHostService.StandaloneGearHovered,
            x, y, w, h, vertices = UiHostService.StandaloneGearVertices / VertexBatch.Floats
        };
    }

    // The settings text and the skin are separate submissions. Check the
    // middle of the nine-slice in the panel's own stream, without acquiring
    // a texture or counting an unrelated button, header or clipped row.
    internal static bool SettingsBackdrop()
    {
        if (KnobPanelService.StandalonePanel is not { Open: true, Collapsed: false } panel ||
            KnobPanelService.StandaloneWindow is not { } window || KnobPanelService.StandaloneVertices <= 0)
            return false;
        var stream = UiHostService.Windows(window.DrawBand);
#if NWNANALOG_STANDALONE
        // Compare the submitted skin against the tint CX actually requests for its settings frame.
        float frameAlpha = CX.Framework.RustHost.UiChromeRgbaToFloats(NativeChrome.White(panel.BgAlpha)).A;
#else
        const float frameAlpha = 1f;
#endif
        const int stride = VertexBatch.Floats;
        for (int i = 0; i < stream.CmdN; i++)
        {
            var cmd = stream.Cmds[i];
            if (cmd.Kind != UiDrawKind.Skin || cmd.Clip || cmd.Tex == 0 || cmd.Alpha != 1f) continue;
            for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
            {
                int a = v * stride, b = (v + 2) * stride;
                var p = stream.Verts;
                if (Math.Abs(p[a] + cmd.OffX - panel.X) > 5 || Math.Abs(p[b] + cmd.OffX - panel.X - panel.W) > 5 ||
                    Math.Abs(p[a + 1] + cmd.OffY - panel.Y) > 5 || Math.Abs(p[b + 1] + cmd.OffY - panel.Y - panel.H) > 5)
                    continue;
                int j = 0;
                while (j < 6 && p[a + (j + 1) * stride - 1] == frameAlpha) j++;
                if (j == 6) return true;
            }
        }
        return false;
    }

    internal static object? SettingsPanel()
    {
        if (KnobPanelService.StandalonePanel is not { } panel ||
            KnobPanelService.StandaloneWindow is not { } window) return null;

        // Observe the panel's own controls and clipping. Never position a row,
        // invoke its handler or read the contents of unrelated editor fields.
        var master = panel.Rows.Find(r => ReferenceEquals(r.K, SpellbookKnobs.Enabled));
        var toggle = panel.Rows.Find(r => ReferenceEquals(r.K, SpellbookKnobs.QuickcastEnabled));
        var size = panel.Rows.Find(r => ReferenceEquals(r.K, SpellbookKnobs.Size));
        var quickKey = panel.Rows.Find(r => ReferenceEquals(r.K, SpellbookKnobs.QuickcastKey));
        var radialKey = panel.Rows.Find(r => ReferenceEquals(r.K, SpellbookKnobs.RadialKey));
        var list = panel.List;
        object? Point(KnobPanel.Row? row, bool value)
        {
            if (!panel.Open || panel.Collapsed || row == null || panel.Greyed(row)) return null;
            float top = panel.RowTop(row);
            float x0, x1, y0, y1;
            if (value) panel.ValueRect(row, top, out x0, out x1, out y0, out y1);
            else panel.BoxRect(row, top, out x0, out x1, out y0, out y1);
            int x = (int)((x0 + x1) * .5f), y = (int)((y0 + y1) * .5f);
            return new
            {
                x, y, label = row.Text, waiting = panel.Waiting(row),
                keyText = row == quickKey || row == radialKey ? panel.KeyBoxText(row) : null,
                hit = list.Contains(x, y) && !list.OverBar(x, y) &&
                    y >= top && y < top + row.H && ReferenceEquals(UiHost.HitTest(x, y), window)
            };
        }
        return new
        {
            open = panel.Open, keyboard = window.WantsKeyboard && UiHost.AnyKeyboardOwner,
            suppress = window.SuppressChords && UiHost.AnySuppressChords,
            vertices = KnobPanelService.StandaloneVertices / VertexBatch.Floats, backdrop = SettingsBackdrop(),
            enabled = SpellbookKnobs.Enabled.V, master = Point(master, false),
            quickcast = SpellbookKnobs.QuickcastEnabled.V, radial = SpellbookKnobs.RadialEnabled.V,
            size = SpellbookKnobs.Size.V, editing = panel.Editing,
            draft = size != null && panel.EditingRow(size) && LiveArea.IsPrivateMenuTrial() ? panel.EditText : "",
            toggle = Point(toggle, false), value = Point(size, true),
            qcBox = Point(quickKey, false), radBox = Point(radialKey, false),
            waiting = panel.WaitingAny, warning = panel.KeyWarning,
            column = new { x = (int)(list.X + list.W * .5f), y = (int)(list.Y + list.H * .5f), offset = list.Offset }
        };
    }

    private static object? Menu(CascadeMenu menu)
    {
        if (!menu.Open) return null;
        int depth = menu.Depth, top = depth - 1;
        var level = menu.Level(top);
        int[] vertices = new int[level.Items.Length];
        foreach (var q in Quads(UiLayer.Popup, UiDrawKind.Text))
        {
            int index = menu.ItemAt(top, q.X, q.Y);
            if ((uint)index < vertices.Length) vertices[index] += 6;
        }
        return new
        {
            depth, hover = level.Hover, vertices = vertices.Sum(),
            rows = level.Items.Select((item, index) =>
            {
                int x = (int)(level.X + level.W * .5f);
                int y = (int)(menu.RowTop(top, index) + menu.ItemH * .5f);
                return new
                {
                    tag = item.Tag as string ?? "", label = item.Label, x, y,
                    child = item.HasChildren, disabled = item.Disabled, vertices = vertices[index],
                    hit = menu.ItemAt(top, x, y) == index && SpellbookService.OwnsStandaloneWindow(UiHost.HitTest(x, y))
                };
            }).ToArray()
        };
    }

    // Read the same CX draw streams consumed by GuiPass. Restrict observations
    // to positive-opacity quads where the CX input owner still holds the point.
    private static IEnumerable<(int X, int Y, uint Texture)> Quads(UiLayer layer, UiDrawKind kind)
    {
        var stream = UiHostService.Windows(layer);
        for (int i = 0; i < stream.CmdN; i++)
        {
            var cmd = stream.Cmds[i];
            if (cmd.Kind != kind || !(cmd.Alpha > 0f)) continue;
            for (int v = cmd.First; v + 5 < cmd.First + cmd.Count; v += 6)
            {
                int a = v * VertexBatch.Floats, b = (v + 2) * VertexBatch.Floats;
                if (!(stream.Verts[a + VertexBatch.Floats - 1] > 0f)) continue;
                int x = (int)(.5f * (stream.Verts[a] + stream.Verts[b]) + cmd.OffX);
                int y = (int)(.5f * (stream.Verts[a + 1] + stream.Verts[b + 1]) + cmd.OffY);
                if (cmd.Clip && (x < cmd.Cx || x >= cmd.Cx + cmd.Cw || y < cmd.Cy || y >= cmd.Cy + cmd.Ch)) continue;
                var owner = UiHost.HitTest(x, y);
                if (owner?.Band == layer && SpellbookService.OwnsStandaloneWindow(owner))
                    yield return (x, y, cmd.Tex);
            }
        }
    }
}
