// Redirect plain HTTP to HTTPS and serve canonical clean URLs for SEO landing pages.
// Unknown paths are left to the asset handler, which returns 404.html.
const CLEAN_PAGES = new Set([
  "/alternatives",
  "/clipboard-manager",
  "/dual-pane-finder",
]);

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.protocol === "http:") {
      url.protocol = "https:";
      return Response.redirect(url.toString(), 301);
    }

    const trimmed = url.pathname.replace(/(\/index\.html|\.html|\/)$/, "");
    if (trimmed !== url.pathname && CLEAN_PAGES.has(trimmed)) {
      url.pathname = trimmed;
      return Response.redirect(url.toString(), 301);
    }

    if (CLEAN_PAGES.has(url.pathname)) {
      const assetUrl = new URL(url.toString());
      assetUrl.pathname = url.pathname + "/";
      return env.ASSETS.fetch(new Request(assetUrl.toString(), request));
    }

    return env.ASSETS.fetch(request);
  },
};
