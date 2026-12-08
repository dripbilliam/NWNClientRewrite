# NWNAnalog technical wiki

The complete site lives in `wiki/site/`. Edit the HTML or shared CSS and JavaScript there. Keep links and assets relative to the page so the same files work from disk and from a GitHub Pages project URL.

The five articles cover overview/runtime, sessions and movement, rendering, resources/storage/caches, and interface/audio. Detailed repository guides live in [docs/](../docs/README.md). Keep the wiki's explanation aligned with those guides while retaining original evidence scope and build identity.

The rendering article is a full technical walkthrough, with in-page navigation, resource/lifetime/render-dependency diagrams, source links, and reference tables. Its maintained repository counterpart is [docs/rendering.md](../docs/rendering.md). Keep both explanations aligned when changing rendering behavior; tables use the shared scrollable wrapper so long technical entries remain readable on narrow screens.

## Preview and validate

Open `wiki/site/index.html` directly, or run these commands from the repository root with Node.js 22.

```powershell
npm run build --prefix wiki
npm run check --prefix wiki
npm run serve --prefix wiki
```

Open `http://127.0.0.1:4174/` for the served preview. Set `WIKI_BASE` to the repository path, such as `/NWNClientRewrite`, to serve a project subpath. The build copies only `wiki/site/` into `wiki/_site/`. The check validates local HTML links, anchor targets, assets and JavaScript syntax. It does not contact external source links or execute browser interactions.

When adding a topic or section, update the top navigation on every page, each page's outline, and the search entries in `wiki/site/assets/wiki.js`. Search is a local in-file index so it works when opened directly from disk. Link implementation references to tracked repository sources; label local reports/fixtures as historical inputs rather than publishing broken workspace links.

For a subpath preview in PowerShell:

```powershell
$env:WIKI_BASE = '/NWNClientRewrite'
npm run serve --prefix wiki
```

Open `http://127.0.0.1:4174/NWNClientRewrite/`. Clear `WIKI_BASE` when returning to a root-path preview.

## Publish

[Open the GitHub Pages wiki](https://dripbilliam.github.io/NWNClientRewrite/).

The [GitHub Pages workflow](../.github/workflows/wiki-pages.yml) builds and checks the wiki on pull requests. Changes to the wiki on `main` or `master` and manual dispatches can publish `wiki/_site/`. Set the repository's Pages source to **GitHub Actions**. Link to repository sources and evidence from the articles. Keep local captures, credentials and private archives outside `wiki/site/`.
