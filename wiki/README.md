# NWNAnalog technical wiki

The complete site lives in `wiki/site/`. Edit the HTML or shared CSS and JavaScript there. Keep links and assets relative to the page so the same files work from disk and from a GitHub Pages project URL.

## Preview and validate

Open `wiki/site/index.html` directly, or run these commands from the repository root with Node.js 22.

```powershell
npm run build --prefix wiki
npm run check --prefix wiki
npm run serve --prefix wiki
```

Open `http://127.0.0.1:4174/` for the served preview. Set `WIKI_BASE` to the repository path, such as `/NWNClientRewrite`, to check a subpath. The build copies only `wiki/site/` into `wiki/_site/`. The check validates local HTML links, anchor targets, assets and JavaScript syntax.

## Publish

[Open the GitHub Pages wiki](https://dripbilliam.github.io/NWNClientRewrite/).

The [GitHub Pages workflow](../.github/workflows/wiki-pages.yml) builds and checks the wiki on pull requests. Changes to the wiki on `main` or `master` and manual dispatches can publish `wiki/_site/`. Set the repository's Pages source to **GitHub Actions**. Link to repository sources and evidence from the articles. Keep local captures, credentials and private archives outside `wiki/site/`.
