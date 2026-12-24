import assert from "node:assert/strict";
import { EventEmitter } from "node:events";
import https from "node:https";
import { test } from "node:test";
import { candidates, checkAccess, choose, fault, plan, problem, summarize } from "./addresses.mjs";

const answer = (asn, total, colo = "HKG", statusCode = 200) => ({ probe: { asn }, result: { statusCode, timings: { total }, rawBody: `h=x\ncolo=${colo}\n` } });
const everywhere = (telecom, unicom, mobile) => [
  ...Array(3).fill(answer(4134, telecom, "SIN")), ...Array(3).fill(answer(4837, unicom, "LAX")), ...Array(2).fill(answer(9808, mobile)), ...Array(2).fill(answer(56041, mobile)),
];
const row = (address, score) => ({ address, score, usable: Number.isFinite(score) });

test("candidates are Cloudflare addresses", () => {
  for (const random of [() => 0, () => 0.999999, Math.random]) {
    for (const address of candidates(40, random)) {
      const [a, b, c, d] = address.split(".").map(Number);
      assert.ok((a === 104 && b >= 16 && b <= 19) || (a === 172 && b === 64 && c >= 144 && c <= 155), address);
      assert.ok(c >= 0 && c <= 255 && d >= 1 && d <= 254, address);
    }
  }
});

test("every carrier counts equally, and one that fails rules an address out", () => {
  const good = summarize("a", everywhere(200, 560, 170));
  assert.equal(good.score, 310);
  assert.deepEqual(good.carriers.Telecom, { ms: 200, places: ["SIN"], good: 3, asked: 3 });
  const oneFailure = everywhere(200, 560, 170);
  oneFailure[0] = answer(4134, 0, "", undefined);
  assert.equal(summarize("a", oneFailure).usable, false);
  assert.equal(summarize("a", everywhere(200, 560, 170).filter(({ probe }) => probe.asn !== 4837)).usable, false);
  assert.equal(summarize("a", []).score, Infinity);
});

test("addresses change only for a clear gain or when one in use fails", () => {
  const current = ["a", "b"];
  assert.equal(choose([row("a", 300), row("b", 310), row("c", 290), row("d", 280)], current), null);
  assert.deepEqual(choose([row("a", 300), row("b", 700), row("c", 290), row("d", 280)], current), ["d", "c"]);
  assert.deepEqual(choose([row("a", 300), row("b", Infinity), row("c", 900)], current), ["a", "c"]);
  // An address in use that no longer serves the name is left out of the rows.
  assert.deepEqual(choose([row("a", 300), row("c", 900)], current), ["a", "c"]);
  assert.deepEqual(choose([row("a", 300), row("c", 310)], []), ["a", "c"]);
  // With too few good results nothing is known well enough to act on.
  assert.equal(choose([row("a", Infinity), row("c", 200)], current), null);
  assert.equal(choose([], current), null);
});

test("an address serves the name if it answers with the page or the domain's own challenge", () => {
  const expects = /"tag_name"/;
  assert.equal(fault({ statusCode: 200, headers: {} }, '{"tag_name":"v1.7"}', expects), null);
  assert.equal(fault({ statusCode: 403, headers: { "cf-mitigated": "challenge" } }, "<html>", expects), null);
  assert.equal(fault({ statusCode: 200, headers: {} }, "another site", expects), "answered 200");
  // Cloudflare refuses names that an address is not meant for, without a challenge.
  assert.equal(fault({ statusCode: 403, headers: {} }, "error code: 1034", expects), "answered 403");
});

test("a connection that drops after the headers counts as a problem", { timeout: 2000 }, async (t) => {
  t.mock.method(https, "get", (options, answer) => {
    // Node reports a dropped response only to those who listen for it.
    const response = Object.assign(new EventEmitter(), { statusCode: 200, headers: {} });
    setImmediate(() => {
      answer(response);
      response.emit("data", '{"tag_name"');
      if (response.listenerCount("error")) response.emit("error", Object.assign(new Error("aborted"), { code: "ECONNRESET" }));
    });
    return new EventEmitter();
  });
  assert.equal(await problem({ name: "cn.test", path: "/latest", expects: /x/ }, "192.0.2.1"), "ECONNRESET");
});

test("records are changed in place, and only this name's", () => {
  const name = "cn.test";
  const records = [
    { id: "1", type: "A", name, content: "a" }, { id: "2", type: "A", name, content: "b" },
    { id: "3", type: "A", name: "deckclip.app", content: "z" }, { id: "4", type: "MX", name, content: "mail" },
  ];
  assert.deepEqual(plan(name, records, ["b", "c"]), { patches: [{ id: "1", content: "c", proxied: false }], posts: [], deletes: [] });
  assert.deepEqual(plan(name, records.slice(1), ["c", "d"]), {
    patches: [{ id: "2", content: "c", proxied: false }], posts: [{ type: "A", name, content: "d", ttl: 300, proxied: false }], deletes: [],
  });
  assert.deepEqual(plan(name, records, ["a"]), { patches: [], posts: [], deletes: [{ id: "2" }] });
  assert.deepEqual(plan(name, records, ["a", "b"]), { patches: [], posts: [], deletes: [] });
});

test("the token is checked by a write that leaves the addresses alone", async (t) => {
  const host = { name: "cn.test" };
  const access = { token: "secret", zone: "zone" };
  const records = [{ id: "1", type: "A", name: host.name, content: "a", ttl: 300 }, { id: "2", type: "A", name: host.name, content: "b", ttl: 300 }];
  const sent = [];
  let refusal = null;
  t.mock.method(globalThis, "fetch", async (url, { method = "GET", headers, body } = {}) => {
    assert.equal(headers.Authorization, "Bearer secret");
    sent.push([method, new URL(url).pathname, body && JSON.parse(body)]);
    return refusal === method ? new Response("Authentication error", { status: 403 }) : Response.json({ result: records });
  });
  await checkAccess(host, access);
  assert.deepEqual(sent, [
    ["GET", "/client/v4/zones/zone/dns_records", undefined],
    ["POST", "/client/v4/zones/zone/dns_records/batch", { patches: [{ id: "1", ttl: 300 }, { id: "2", ttl: 300 }] }],
  ]);
  // A token that may only read fails at the write, one that is revoked already at the read.
  for (refusal of ["GET", "POST"]) {
    await assert.rejects(checkAccess(host, access), (error) => /could not update cn\.test.*403/.test(error.message) && !error.message.includes("secret"));
  }
});
