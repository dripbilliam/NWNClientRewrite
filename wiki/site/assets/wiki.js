(() => {
  "use strict";

  // Keep the topic index within the folder so search also works from file://.
  const entries = [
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
