(() => {
  "use strict";

  // Keep the topic index within the folder so search also works from file://.
  const entries = [
    ["Runtime and rendering capability gates","Rendering","rendering.html#runtime-selection-and-capability-gates","profiles requested available used native engine standard renderer"],
    ["Coordinates and geometry","Rendering","rendering.html#coordinates-model-data-and-geometry","axis normals quaternion winding bounds source model"],
    ["Workers and dependencies","Rendering","rendering.html#workers-and-dependency-preparation","decode texture txi palette supermodel cache upload"],
    ["Shared resources and private placements","Rendering","rendering.html#shared-resources-and-private-placements","pool templates model actor ownership material"],
    ["Streaming and publication budgets","Rendering","rendering.html#streaming-staging-and-publication-budgets","3ms 15ms loading ramp player ready staging adoption pending"],
    ["Texture palettes and animation","Rendering","rendering.html#textures-palettes-and-animated-sampling","plt palette rgba compressed mipmaps anisotropy proxy cycle"],
    ["Material shader variants","Rendering","rendering.html#material-selection-and-shader-variants","normal tangent reflection garment quality shader provenance"],
    ["Transparency and draw order","Rendering","rendering.html#transparency-draw-order-and-framebuffer-dependencies","alpha cutout opaque additive framebuffer buckets"],
    ["Shadow systems","Rendering","rendering.html#shadow-systems-and-their-gates","shadow map stencil topology bsp lights native admission"],
    ["Camera projection and LOD","Rendering","rendering.html#camera-projection-lod-and-interaction-views","vertical fov keep height aspect viewport picking model detail"],
    ["Static drawing and batching","Rendering","rendering.html#static-drawing-and-batching","multimesh instancing merging draw calls eligibility transforms"],
    ["Water and scene copies","Rendering","rendering.html#water-and-scene-copy-lifetime","water reflection framebuffer wind current frame copy msaa"],
    ["Ambient occlusion","Rendering","rendering.html#ambient-occlusion-and-complete-scene-evidence","ao depth multisample opaque certificate scene population"],
    ["Grass sky and weather","Rendering","rendering.html#grass-sky-and-weather","grass atlas wind bsp dawn day dusk night rain snow cover"],
    ["Compositor ownership and order","Rendering","rendering.html#compositor-ownership-and-order","camera stack particle bloom final color gpu callback"],
    ["Colour gamma and postprocessing","Rendering","rendering.html#colour-transfer-gamma-and-spatial-postprocessing","gamma ldr hdr tonemap contrast vibrance sharpen toon depth field bloom"],
    ["Rendering diagnosis","Rendering","rendering.html#diagnose-a-rendering-problem-by-stage","black missing model loading hitch particles leak invalidation"],
    ["Browser and characters","Session & world","session.html#vault","vault profiles selection filtering rejection reconnect characters"],
    ["Workers and publication","Rendering","rendering.html#publication","stream staging player ready loading complete budget"],
    ["Retirement and acceptance","Rendering","rendering.html#lifecycle","cancellation lifetime generation validation cleanup"],
    ["Resource precedence","Storage & caches","storage.html#resolution","archives key bif hak workshop override portrait winning resource"],
    ["Memory residency","Storage & caches","storage.html#memory","ram payload fraction budget coalescing decoded eviction"],
    ["Disk caches","Storage & caches","storage.html#disk","raw prepared checksum sha256 sha1 queue temporary cache corruption"],
    ["NWSync and prework","Storage & caches","storage.html#nwsync","download installed sqlite reader prework manifests lease delete reclaim"],
    ["Data paths","Storage & caches","storage.html#paths","portable data godot config folders preferences logs vault"],
    ["Durable data and backups","Storage & caches","storage.html#durable","dpapi login credentials import documents backup restore partial"],
    ["Text and characters","Interface","interface.html#text","dialogue creation progression token localization clipping"],
    ["Launch and runtime", "Overview", "index.html#runtime", "powerShell join-native core e bootstrap multiplayer"],
    ["Evidence and scope", "Overview", "index.html#evidence", "stock build decomp ghidra pinned denseperf profiling"],
    ["Session boundary", "Session & world", "session.html#session", "admission replication protocol host electron node transport reconnect"],
    ["Resource resolution", "Session & world", "session.html#resources", "nwsync catalog manifest archives workshop installed cache precedence"],
    ["World publication", "Session & world", "session.html#streaming", "loading terrain area objects creatures worker stream appearances"],
    ["Movement prediction", "Session & world", "session.html#movement", "collision walkmesh path planner walk input server correction"],
    ["Prepared resources", "Rendering", "rendering.html#scene", "mesh model pool texture tiles bsp draw buckets"],
    ["Materials and visibility", "Rendering", "rendering.html#visibility", "alpha translucency fade reveal fog shader occlusion"],
    ["Lighting and shadows", "Rendering", "rendering.html#lights", "lights finite budget shadow maps priority enhanced"],
    ["Rigs and playback", "Rendering", "rendering.html#rigs", "animation skin pose clips clocks attachments native"],
    ["Particles", "Rendering", "rendering.html#particles", "cx emitter vfx collision weather wind simulation batch"],
    ["Classic windows and input", "Interface", "interface.html#windows", "gui layout fonts modal pointer interaction windows"],
    ["Settings", "Interface", "interface.html#settings", "options save cancel preferences controls display"],
    ["Inventory icons", "Interface", "interface.html#inventory", "items guiicon palette viewport equipment grid baseitems"],
    ["Server NUI", "Interface", "interface.html#nui", "jui server bind token serial events windows"],
    ["Audio", "Interface", "interface.html#audio", "music ambience streams playback area transitions"]
  ];

  const search = document.getElementById("site-search");
  const input = document.getElementById("search-query");
  const panel = document.getElementById("search-panel");
  const results = document.getElementById("search-results");
  const status = document.getElementById("search-status");
  search.hidden = false;

  function renderSearch() {
    const query = input.value.trim().toLowerCase();
    if (!query) {
      panel.hidden = true;
      results.replaceChildren();
      status.textContent = "";
      return;
    }

    const terms = query.split(/\s+/);
    const matches = entries
      .filter(([title, topic, href, termsText]) =>
        terms.every(term => [title, topic, href, termsText].join(" ").toLowerCase().includes(term)))
      .sort((left, right) =>
        Number(right[0].toLowerCase().includes(query)) - Number(left[0].toLowerCase().includes(query)));
    const links = matches.slice(0, 8).map(([title, topic, href]) => {
      const item = document.createElement("li");
      const link = document.createElement("a");
      const label = document.createElement("small");
      link.href = href;
      link.textContent = title;
      label.textContent = topic;
      link.append(label);
      item.append(link);
      return item;
    });

    results.replaceChildren(...links);
    status.textContent = matches.length ? "Matching sections" : "No matching sections";
    panel.hidden = false;
  }

  input.addEventListener("input", renderSearch);
  input.addEventListener("focus", renderSearch);
  search.addEventListener("focusout", event => {
    if (!search.contains(event.relatedTarget)) panel.hidden = true;
  });
  search.addEventListener("keydown", event => {
    if (event.key === "Escape") {
      input.value = "";
      input.focus();
      renderSearch();
    }
    if (event.key === "ArrowDown" && event.target === input) {
      const first = results.querySelector("a");
      if (first && !panel.hidden) {
        event.preventDefault();
        first.focus();
      }
    }
  });
  document.addEventListener("keydown", event => {
    if (event.key === "/" && !event.altKey && !event.ctrlKey && !event.metaKey
        && !(event.target instanceof Element && event.target.closest("input, textarea, select, [contenteditable]"))) {
      event.preventDefault();
      input.focus();
    }
  });
})();
