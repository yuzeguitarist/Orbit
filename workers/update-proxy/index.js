// Serves Orbit's releases from Cloudflare for people who cannot reach GitHub reliably.
// It only repeats what GitHub publishes. Orbit verifies the Developer ID signature and version itself.

const REPO = "yuzeguitarist/Orbit";
const ASSET = "Orbit.dmg";
// GitHub limits requests per address, and Workers share theirs, so it refuses some of them. A stored answer hides that.
const FRESH_MS = 10 * 60 * 1000;
const STALE_MS = 60 * 60 * 1000;
const TAG = /^v\d+(\.\d+){1,3}$/;
const SHA256 = /^[0-9a-f]{64}$/;

export default {
  async fetch(request, env, ctx) {
    if (request.method !== "GET") return text("Method Not Allowed", 405, { Allow: "GET" });
    const url = new URL(request.url);
    if (url.pathname === "/latest") return latest(url.origin, env, ctx);
    const [, tag] = url.pathname.match(/^\/download\/([^/]+)\/Orbit\.dmg$/) ?? [];
    const sha256 = url.searchParams.get("sha256") ?? "";
    if (TAG.test(tag) && SHA256.test(sha256)) return download(url.origin, tag, sha256, ctx);
    return text("Not Found", 404);
  },
};

/** The latest release in GitHub's format, reduced to what Orbit reads. */
async function latest(origin, env, ctx) {
  const stored = await env.RELEASES.get("latest", { type: "json", cacheTtl: 60 });
  const age = Date.now() - (stored?.checkedAt ?? 0);
  // Orbit asks once a day, so replacing an old answer is worth a short wait. A recent one is refreshed for the next visitor.
  const release = age < STALE_MS ? stored : ((await refresh(env)) ?? stored);
  if (age >= FRESH_MS && age < STALE_MS) ctx.waitUntil(refresh(env));
  if (!release) return text("Upstream unavailable", 502);
  const { tag, page, sha256 } = release;
  const body = {
    tag_name: tag,
    html_url: page,
    assets: [{
      name: ASSET,
      digest: `sha256:${sha256}`,
      // The hash is part of the address, so replacing the file on GitHub never serves an old copy.
      browser_download_url: `${origin}/download/${tag}/${ASSET}?sha256=${sha256}`,
    }],
  };
  return Response.json(body, { headers: { "Cache-Control": "no-store" } });
}

/** Stores GitHub's latest release. The last good answer stays in place when GitHub has none. */
async function refresh(env) {
  try {
    const headers = { Accept: "application/vnd.github+json", "User-Agent": "OrbitUpdateProxy" };
    // Optional. GitHub counts requests with a token separately and does not refuse them.
    if (env.GITHUB_TOKEN) headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
    const response = await fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
      headers,
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) throw new Error(`GitHub answered ${response.status}`);
    const release = reduce(await response.json());
    await env.RELEASES.put("latest", JSON.stringify(release));
    return release;
  } catch (error) {
    console.error(JSON.stringify({ message: "latest release unavailable", error: String(error) }));
    return null;
  }
}

function reduce({ tag_name: tag, html_url: page, assets }) {
  const sha256 = assets?.find(({ name }) => name === ASSET)?.digest?.replace(/^sha256:/, "") ?? "";
  if (!TAG.test(tag) || !SHA256.test(sha256)) throw new Error("The latest release has no verifiable Orbit.dmg");
  return { tag, page, sha256, checkedAt: Date.now() };
}

async function download(origin, tag, sha256, ctx) {
  const key = new Request(`${origin}/download/${tag}/${ASSET}?sha256=${sha256}`);
  const stored = await caches.default.match(key);
  if (stored) return stored;

  let upstream;
  try {
    upstream = await fetch(`https://github.com/${REPO}/releases/download/${tag}/${ASSET}`);
  } catch (error) {
    console.error(JSON.stringify({ message: "download unavailable", tag, error: String(error) }));
    return text("Upstream unavailable", 502);
  }
  if (!upstream.ok) return text("Not Found", upstream.status === 404 ? 404 : 502);

  const headers = new Headers({
    "Content-Type": "application/x-apple-diskimage",
    "Cache-Control": "public, max-age=2592000, immutable",
  });
  const length = upstream.headers.get("Content-Length");
  if (length) headers.set("Content-Length", length);
  const response = new Response(upstream.body, { headers });
  ctx.waitUntil(caches.default.put(key, response.clone()));
  return response;
}

function text(message, status, headers = {}) {
  return new Response(message, { status, headers: { "Cache-Control": "no-store", ...headers } });
}
