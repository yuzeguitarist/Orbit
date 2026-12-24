// Compares Cloudflare addresses from mainland China with the public Globalping probes.
// It requests Cloudflare's own trace page, so the results do not depend on this Worker. The free limit is 250 probes an hour.
const inUse = ["104.18.43.1", "104.18.47.1"];
const alternatives = ["104.18.40.1", "104.18.36.10", "172.64.150.1", "104.21.91.229", "172.67.181.66"];
const networks = { 4134: "Telecom", 4837: "Unicom", 9808: "Mobile", 56041: "Mobile" };
const api = "https://api.globalping.io/v1/measurements";

const median = (values) => values.sort((a, b) => a - b)[Math.floor(values.length / 2)];

async function measure(target) {
  const response = await fetch(api, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      type: "http",
      target,
      locations: Object.keys(networks).map((asn) => ({ magic: `AS${asn}`, limit: networks[asn] === "Mobile" ? 2 : 3 })),
      measurementOptions: { protocol: "HTTPS", request: { host: "www.cloudflare.com", path: "/cdn-cgi/trace", method: "GET" } },
    }),
  });
  if (!response.ok) throw new Error(`Globalping answered ${response.status}: ${await response.text()}`);
  const { id } = await response.json();
  for (let attempt = 0; ; attempt++) {
    await new Promise((resolve) => setTimeout(resolve, 1000));
    const { status, results } = await (await fetch(`${api}/${id}`)).json();
    if (status !== "in-progress" || attempt === 25) return results;
  }
}

const addresses = process.argv.length > 2 ? process.argv.slice(2) : [...inUse, ...alternatives];
const rows = await Promise.all(addresses.map(async (address) => {
  const row = { address };
  const results = await measure(address);
  for (const network of new Set(Object.values(networks))) {
    const answers = results.filter(({ probe }) => networks[probe.asn] === network);
    const usable = answers.filter(({ result }) => result.statusCode === 200);
    const places = new Set(usable.map(({ result }) => result.rawBody?.match(/^colo=(\w+)/m)?.[1]));
    row[network] = usable.length
      ? `${median(usable.map(({ result }) => result.timings.total))} ms ${[...places].join("/")} (${usable.length}/${answers.length})`
      : `failed (0/${answers.length})`;
  }
  return row;
}));
console.table(rows);
