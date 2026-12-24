import assert from "node:assert/strict";
import { beforeEach, test } from "node:test";
import worker from "./index.js";

const origin = "https://proxy.test";
const sha = "a".repeat(64);
const release = (changes = {}) => ({
  tag_name: "v1.8",
  html_url: "https://github.com/yuzeguitarist/Orbit/releases/tag/v1.8",
  body: "Release notes that Orbit does not read",
  assets: [
    { name: "notes.txt", browser_download_url: "https://github.com/notes.txt" },
    { name: "Orbit.dmg", digest: `sha256:${sha}`, browser_download_url: "https://github.com/Orbit.dmg" },
  ],
  ...changes,
});

let stored, releases, requests, upstream;

beforeEach(() => {
  stored = new Map();
  requests = [];
  releases = new Map();
  globalThis.caches = {
    default: {
      match: async (key) => stored.get(key.url)?.clone(),
      put: async (key, response) => void stored.set(key.url, new Response(await response.arrayBuffer(), response)),
    },
  };
  globalThis.fetch = async (url, init = {}) => {
    requests.push({ url, headers: init.headers ?? {} });
    return upstream(url);
  };
  console.error = () => {};
});

const environment = (extra = {}) => ({
  RELEASES: {
    get: async (key, { type } = {}) => (type === "json" ? JSON.parse(releases.get(key) ?? "null") : (releases.get(key) ?? null)),
    put: async (key, value) => void releases.set(key, value),
  },
  ...extra,
});

async function get(path, { env = environment(), method = "GET" } = {}) {
  const pending = [];
  const response = await worker.fetch(new Request(origin + path, { method }), env, { waitUntil: (work) => pending.push(work) });
  const body = await response.text();
  await Promise.all(pending);
  return { status: response.status, headers: response.headers, body };
}

test("the feed keeps only what Orbit reads and points the download here", async () => {
  upstream = async () => Response.json(release());
  const { status, body, headers } = await get("/latest");
  assert.equal(status, 200);
  assert.equal(headers.get("cache-control"), "no-store");
  assert.deepEqual(JSON.parse(body), {
    tag_name: "v1.8",
    html_url: "https://github.com/yuzeguitarist/Orbit/releases/tag/v1.8",
    assets: [{ name: "Orbit.dmg", digest: `sha256:${sha}`, browser_download_url: `${origin}/download/v1.8/Orbit.dmg?sha256=${sha}` }],
  });
  assert.equal(requests[0].url, "https://api.github.com/repos/yuzeguitarist/Orbit/releases/latest");
  assert.equal(requests[0].headers.Authorization, undefined);
});

test("a stored release is answered at once and refreshed behind the scenes", async (t) => {
  t.mock.timers.enable({ apis: ["Date"], now: 1_800_000_000_000 });
  const tag = async (env) => JSON.parse((await get("/latest", { env })).body).tag_name;
  upstream = async () => Response.json(release());
  assert.equal(await tag(environment({ GITHUB_TOKEN: "token" })), "v1.8");
  assert.equal(requests[0].headers.Authorization, "Bearer token");

  upstream = async () => Response.json(release({ tag_name: "v1.9" }));
  t.mock.timers.tick(9 * 60_000);
  assert.equal(await tag(), "v1.8");
  assert.equal(requests.length, 1);
  t.mock.timers.tick(2 * 60_000);
  assert.equal(await tag(), "v1.8");
  assert.equal(requests.length, 2);
  assert.equal(await tag(), "v1.9");
  assert.equal(requests.length, 2);
});

test("an old release is checked first, and an outage serves the last good one", async (t) => {
  t.mock.timers.enable({ apis: ["Date"], now: 1_800_000_000_000 });
  upstream = async () => Response.json(release());
  const first = await get("/latest");
  t.mock.timers.tick(24 * 60 * 60_000);
  for (const outage of [async () => new Response("limited", { status: 403 }), async () => { throw new Error("offline"); }, async () => new Response("<html>")]) {
    upstream = outage;
    const answer = await get("/latest");
    assert.deepEqual([answer.status, answer.body], [200, first.body]);
  }
  upstream = async () => Response.json(release({ tag_name: "v1.9" }));
  assert.equal(JSON.parse((await get("/latest")).body).tag_name, "v1.9");
});

test("GitHub's web pages step in when the API refuses", async () => {
  const other = "b".repeat(64);
  const entry = (name, hash) => `<a href="/yuzeguitarist/Orbit/releases/download/v1.9/${name}" rel="nofollow">${name}</a><span>${hash ? `sha256:${hash}` : ""}</span>`;
  let assets = entry("Orbit.dmg.sig", other) + entry("Orbit.dmg", sha) + entry("Z.zip", other);
  upstream = async (url) => {
    if (url.startsWith("https://api.")) return new Response("limited", { status: 403 });
    if (url.endsWith("/releases/latest")) return new Response(null, { status: 302, headers: { Location: "https://github.com/yuzeguitarist/Orbit/releases/tag/v1.9" } });
    assert.equal(url, "https://github.com/yuzeguitarist/Orbit/releases/expanded_assets/v1.9");
    return new Response(assets);
  };
  const { assets: [asset], tag_name, html_url } = JSON.parse((await get("/latest")).body);
  assert.deepEqual([tag_name, html_url, asset.digest], ["v1.9", "https://github.com/yuzeguitarist/Orbit/releases/tag/v1.9", `sha256:${sha}`]);

  // A missing hash must not be borrowed from the next file.
  releases.clear();
  assets = entry("Orbit.dmg") + entry("Z.zip", other);
  assert.equal((await get("/latest")).status, 502);
});

test("a release Orbit could not verify is never announced", async () => {
  for (const changes of [{ tag_name: "nightly" }, { assets: [] }, { assets: undefined },
    { assets: [{ name: "Orbit.dmg" }] }, { assets: [{ name: "Orbit.dmg", digest: "sha256:abc" }] }]) {
    upstream = async () => Response.json(release(changes));
    assert.equal((await get("/latest")).status, 502);
  }
  assert.equal(releases.size, 0);
});

test("a download is streamed once and then served from the cache", async () => {
  upstream = async () => new Response("image", { headers: { "Content-Length": "5", "Set-Cookie": "a=b" } });
  const path = `/download/v1.8/Orbit.dmg?sha256=${sha}`;
  for (let i = 0; i < 2; i++) {
    const { status, body, headers } = await get(path + (i ? "&extra=1" : ""));
    assert.deepEqual([status, body, headers.get("content-type"), headers.get("content-length")], [200, "image", "application/x-apple-diskimage", "5"]);
    assert.equal(headers.get("set-cookie"), null);
  }
  assert.deepEqual(requests.map(({ url }) => url), ["https://github.com/yuzeguitarist/Orbit/releases/download/v1.8/Orbit.dmg"]);

  await get(`/download/v1.8/Orbit.dmg?sha256=${"b".repeat(64)}`);
  assert.equal(requests.length, 2);
});

test("failed downloads are not cached", async () => {
  const path = `/download/v1.8/Orbit.dmg?sha256=${sha}`;
  upstream = async () => new Response("", { status: 404 });
  assert.equal((await get(path)).status, 404);
  upstream = async () => new Response("", { status: 503 });
  assert.equal((await get(path)).status, 502);
  upstream = async () => { throw new Error("offline"); };
  assert.equal((await get(path)).status, 502);
  assert.equal(stored.size, 0);
});

test("nothing else is proxied", async () => {
  upstream = async () => assert.fail("must not reach GitHub");
  for (const path of ["/", "/latest/", "/download/v1.8/Deck.dmg", `/download/v1.8/Orbit.dmg`, `/download/v1.8/Orbit.dmg?sha256=${"A".repeat(64)}`,
    `/download/main/Orbit.dmg?sha256=${sha}`, `/download/..%2Fv1.8/Orbit.dmg?sha256=${sha}`, "/https://example.com"]) {
    assert.equal((await get(path)).status, 404, path);
  }
  const post = await get("/latest", { method: "POST" });
  assert.deepEqual([post.status, post.headers.get("allow")], [405, "GET"]);
});
