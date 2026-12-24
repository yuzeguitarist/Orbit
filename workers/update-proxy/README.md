# Orbit update proxy

A Cloudflare Worker that repeats Orbit's latest GitHub release for people who cannot reach GitHub reliably.

| Path | Answer |
| --- | --- |
| `/latest` | The latest release, reduced to what Orbit reads. It comes from KV and is refreshed when it is older than ten minutes. |
| `/download/<tag>/Orbit.dmg?sha256=<hash>` | The disk image, cached by Cloudflare. |

Orbit does not have to trust it. The app checks the hash, the Developer ID signature and the version itself.

## Two hostnames

Orbit asks both at once and uses the first answer, also for the download. If neither answers, it asks GitHub.

- `orbit-update-proxy.deckclip.app` is a Custom Domain on Cloudflare's normal routing.
- `orbit-update-proxy-cn.deckclip.app` is a Worker route. Its A records are **DNS only** and point at Cloudflare addresses
  that are close to mainland China. Turning the orange cloud on replaces them with the normal ones and undoes the point.

Cloudflare does not promise where an address leads, so measure again when updates get slow there:

```sh
node china-latency.mjs                              # the addresses in use and some alternatives
node china-latency.mjs 104.18.43.1 104.18.47.1      # only these
```

Medians on 2026-12-24, for one small HTTPS request from Globalping probes in each network:

| Address | China Telecom | China Unicom | China Mobile |
| --- | --- | --- | --- |
| `104.18.43.1` (in use) | 193 ms, Singapore | 575 ms, Los Angeles | 205 ms, Hong Kong |
| `104.18.47.1` (in use) | 199 ms, Singapore | 561 ms, Los Angeles | 336 ms, Hong Kong |
| `104.21.91.229` (normal) | 681 ms, Amsterdam | 618 ms, Los Angeles | 550 ms, Hong Kong |
| `172.67.181.66` (normal) | 690 ms, Amsterdam | 533 ms, Los Angeles | 4810 ms, Los Angeles |

## Deploy

```sh
node --test
npx wrangler deploy
```

No secrets are needed. GitHub's API refuses some requests from addresses that Workers share, so the release then comes from
GitHub's public web pages. If both fail, the last good answer stays in place until a later request succeeds. An optional
`GITHUB_TOKEN` secret makes the API reliable, should those pages ever change.
