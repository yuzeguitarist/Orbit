// Keeps the mainland China route on Cloudflare addresses that are fast there.
//
//   node addresses.mjs                 measure and print, change nothing
//   node addresses.mjs 104.18.43.1     measure only these addresses
//   node addresses.mjs --apply         also update DNS (CLOUDFLARE_DNS_TOKEN, CLOUDFLARE_ZONE_ID)
//
// Globalping's public probes request Cloudflare's own trace page, so nothing about this Worker leaves the machine.

import { appendFileSync } from "node:fs";
import https from "node:https";
import { pathToFileURL } from "node:url";

/** The DNS-only names to maintain, and a page that proves an address really serves them. */
const hosts = [{ name: "orbit-update-proxy-cn.deckclip.app", path: "/latest", expects: /"tag_name":"v[\d.]+"/ }];

const addressesPerHost = 2;
/** Routes change by the hour. Moving for a small gain would only trade one good address for another. */
const worthwhileGain = 0.8;

const carriers = {
  Telecom: [{ asn: 4134, probes: 3 }],
  Unicom: [{ asn: 4837, probes: 3 }],
  Mobile: [{ asn: 9808, probes: 2 }, { asn: 56041, probes: 2 }],
};

/** Half of the candidates come from ranges that have measured well, half from the wider ranges around them. */
export function candidates(count, random = Math.random) {
  const pick = (from, to) => from + Math.floor(random() * (to - from + 1));
  return Array.from({ length: count }, (_, i) => {
    if (i % 2) return `104.${pick(16, 19)}.${pick(0, 255)}.${pick(1, 254)}`;
    return i % 4 ? `172.64.${pick(144, 155)}.${pick(1, 254)}` : `104.18.${pick(32, 47)}.${pick(1, 254)}`;
  });
}

const median = (values) => values.toSorted((a, b) => a - b)[Math.floor(values.length / 2)];

/** One address's results per carrier. The score is the average of their medians, so no carrier is sacrificed for another. */
export function summarize(address, results) {
  const row = { address, usable: true, carriers: {} };
  for (const [carrier, networks] of Object.entries(carriers)) {
    const answers = results.filter(({ probe }) => networks.some(({ asn }) => asn === probe.asn));
    const good = answers.filter(({ result }) => result.statusCode === 200 && result.timings?.total > 0);
    const places = new Set(good.map(({ result }) => result.rawBody?.match(/^colo=(\w+)/m)?.[1] ?? "?"));
    // Two probes are the least that can outvote a single bad line.
    if (good.length < 2 || good.length < answers.length) row.usable = false;
    row.carriers[carrier] = { ms: good.length ? median(good.map(({ result }) => result.timings.total)) : null, places: [...places], good: good.length, asked: answers.length };
  }
  const times = Object.values(row.carriers).map(({ ms }) => ms);
  row.score = row.usable ? Math.round(times.reduce((sum, ms) => sum + ms, 0) / times.length) : Infinity;
  return row;
}

/** The addresses to use, or null to leave things as they are. A current address missing from the rows no longer serves the name. */
export function choose(rows, current, count = addressesPerHost) {
  const usable = rows.filter((row) => row.usable).sort((a, b) => a.score - b.score);
  if (usable.length < count) return null;
  const best = usable.slice(0, count);
  const inUse = current.map((address) => usable.find((row) => row.address === address));
  const slowest = (list) => Math.max(...list.map(({ score }) => score));
  if (current.length === count && inUse.every(Boolean) && slowest(best) > slowest(inUse) * worthwhileGain) return null;
  return best.map(({ address }) => address);
}

/** Changes existing records in place, so the name never stops resolving. Only A records of exactly this name are touched. */
export function plan(name, records, wanted) {
  const own = records.filter((record) => record.type === "A" && record.name === name);
  const spare = own.filter(({ content }) => !wanted.includes(content));
  const missing = wanted.filter((address) => !own.some(({ content }) => content === address));
  const patches = missing.slice(0, spare.length).map((content, i) => ({ id: spare[i].id, content, proxied: false }));
  const posts = missing.slice(spare.length).map((content) => ({ type: "A", name, content, ttl: 300, proxied: false }));
  const deletes = spare.slice(missing.length).map(({ id }) => ({ id }));
  return { patches, posts, deletes };
}

async function json(url, options) {
  const response = await fetch(url, { ...options, signal: AbortSignal.timeout(20_000) });
  if (!response.ok) throw new Error(`${new URL(url).host} answered ${response.status}: ${(await response.text()).slice(0, 300)}`);
  return response.json();
}

async function measure(address) {
  const api = "https://api.globalping.io/v1/measurements";
  const { id } = await json(api, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      type: "http",
      target: address,
      locations: Object.values(carriers).flat().map(({ asn, probes }) => ({ magic: `AS${asn}`, limit: probes })),
      measurementOptions: { protocol: "HTTPS", request: { host: "www.cloudflare.com", path: "/cdn-cgi/trace", method: "GET" } },
    }),
  });
  for (let attempt = 0; attempt < 30; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 1000));
    const { status, results } = await json(`${api}/${id}`);
    if (status !== "in-progress") return summarize(address, results);
  }
  throw new Error(`${address} was not measured in time`);
}

async function resolve(name) {
  const { Answer = [] } = await json(`https://dns.google/resolve?name=${name}&type=A`);
  return Answer.filter(({ type }) => type === 1).map(({ data }) => data);
}

/**
 * What is wrong with an address's answer, or null. The domain's Bot Fight Mode challenges GitHub's runners. That challenge
 * comes from the domain's own settings, after its certificate was checked, so the address does serve the name.
 */
export function fault({ statusCode, headers }, body, expects) {
  if (headers["cf-mitigated"] === "challenge" || (statusCode === 200 && expects.test(body))) return null;
  return `answered ${statusCode}`;
}

/** Asks for the host's own page at this address, with the usual certificate check. */
export function problem({ name, path, expects }, address) {
  return new Promise((done) => {
    const failed = (error) => done(error.code ?? error.message);
    const request = https.get({ host: address, servername: name, path, headers: { Host: name }, timeout: 15_000 }, (response) => {
      let body = "";
      response.on("data", (chunk) => (body += chunk)).on("end", () => done(fault(response, body, expects))).on("error", failed);
    });
    request.on("timeout", () => request.destroy(new Error("timed out"))).on("error", failed);
  });
}

/** Sends the changes that `changes` makes of the name's current records. */
async function update({ name }, { token, zone }, changes) {
  const api = `https://api.cloudflare.com/client/v4/zones/${zone}/dns_records`;
  const headers = { Authorization: `Bearer ${token}`, "Content-Type": "application/json" };
  const { result } = await json(`${api}?type=A&name=${name}`, { headers });
  await json(`${api}/batch`, { method: "POST", headers, body: JSON.stringify(changes(result)) });
}

/**
 * Writes each record's TTL back as it is, so a token that cannot change DNS shows tonight and not when an address fails.
 * Leaving the address out means that this can never undo a change someone makes at the same moment.
 */
export async function checkAccess(host, access) {
  try {
    await update(host, access, (records) => ({ patches: records.map(({ id, ttl }) => ({ id, ttl })) }));
  } catch (error) {
    throw new Error(`CLOUDFLARE_DNS_TOKEN could not update ${host.name}. ${error.message}`);
  }
}

function table(rows, current) {
  const cell = ({ ms, places, good, asked }) => (good ? `${ms} ms ${places.join("/")}${good < asked ? ` (${good}/${asked})` : ""}` : `failed (0/${asked})`);
  const names = Object.keys(carriers);
  return [`| Address | ${names.join(" | ")} | Average |`, `|${" --- |".repeat(names.length + 2)}`,
    ...rows.toSorted((a, b) => a.score - b.score).map((row) =>
      `| ${row.address}${current.includes(row.address) ? " (in use)" : ""} | ${names.map((name) => cell(row.carriers[name])).join(" | ")} | ${row.usable ? `${row.score} ms` : "unusable"} |`),
  ].join("\n");
}

function report(text) {
  console.log(text);
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${text}\n\n`);
}

async function main(args) {
  const only = args.filter((arg) => !arg.startsWith("--"));
  const { CLOUDFLARE_DNS_TOKEN: token, CLOUDFLARE_ZONE_ID: zone } = process.env;
  const applying = args.includes("--apply");
  if (applying && (!token || !zone)) throw new Error("--apply needs CLOUDFLARE_DNS_TOKEN and CLOUDFLARE_ZONE_ID");
  if (applying) for (const host of hosts) await checkAccess(host, { token, zone });

  const inUse = Object.fromEntries(await Promise.all(hosts.map(async ({ name }) => [name, await resolve(name)])));
  const current = [...new Set(Object.values(inUse).flat())];
  const addresses = only.length ? only : [...new Set([...current, ...candidates(10)])];
  const settled = await Promise.allSettled(addresses.map(measure));
  const rows = settled.filter(({ status }) => status === "fulfilled").map(({ value }) => value);
  if (!rows.length) {
    // Often the hourly limit for an address that GitHub's runners share. Tomorrow's run tries again.
    report(`Nothing was measured, so DNS stays as it is. ${settled[0].reason.message.split(":")[0]}.`);
    if (process.env.GITHUB_ACTIONS) console.log("::warning::Globalping measured nothing. DNS stays as it is.");
    return;
  }
  report(table(rows, current));
  if (only.length) return;

  for (const host of hosts) {
    // An address in use that could not be measured says something about the measurement, not about the address.
    if (!inUse[host.name].every((address) => rows.some((row) => row.address === address))) {
      report(`\`${host.name}\` stays as it is, because its own addresses could not be measured.`);
      continue;
    }
    // Only addresses that answer for this name take part, so a restricted one can never be chosen.
    const problems = await Promise.all(rows.map(({ address }) => problem(host, address)));
    rows.forEach(({ address }, i) => problems[i] && report(`${address} is left out: ${problems[i]}.`));
    if (problems.every(Boolean)) throw new Error(`No address answered for ${host.name}, so DNS stays as it is.`);
    const wanted = choose(rows.filter((_, i) => !problems[i]), inUse[host.name]);
    if (!wanted) report(`\`${host.name}\` stays on ${inUse[host.name].join(", ")}.`);
    else if (!applying) report(`\`${host.name}\` would move from ${inUse[host.name].join(", ")} to ${wanted.join(", ")}.`);
    else {
      await update(host, { token, zone }, (records) => plan(host.name, records, wanted));
      report(`\`${host.name}\` moved from ${inUse[host.name].join(", ")} to ${wanted.join(", ")}.`);
    }
  }
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) await main(process.argv.slice(2));
