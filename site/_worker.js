// Pages advanced-mode worker: serves the complete x86_64 ISO at one clean URL
// by streaming the GitHub Release parts in order, with Range support for
// resume. Keep the public path extensionless: Cloudflare's edge intercepts
// Range requests for .iso URLs before the worker sees them.
//
// Use FixedLengthStream + native pipeTo for the body so the Workers CPU budget
// is not spent pumping 3.4 GB chunk-by-chunk through JavaScript.
const ISO_PATH = "/iso/tom-x86_64";
const LEGACY_ISO_PATH = "/iso/tom-x86_64.iso";

async function loadIso(env, url) {
  const response = await env.ASSETS.fetch(new Request(new URL("/releases.json", url)));
  if (!response.ok) return null;
  const data = await response.json();
  const release = (data.releases || []).find((item) => item.arch === "x86_64");
  const iso = release && release.iso;
  if (!iso || !Array.isArray(iso.parts) || iso.parts.length === 0) return null;
  return iso;
}

function parseRange(header, total) {
  if (!header) return { start: 0, end: total - 1, status: 200 };
  const match = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
  if (!match || (match[1] === "" && match[2] === "")) return null;
  let start;
  let end;
  if (match[1] === "") {
    start = Math.max(0, total - Number(match[2]));
    end = total - 1;
  } else {
    start = Number(match[1]);
    end = match[2] === "" ? total - 1 : Math.min(Number(match[2]), total - 1);
  }
  if (!Number.isFinite(start) || !Number.isFinite(end) || start > end || start >= total) return null;
  return { start, end, status: 206 };
}

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    if (url.pathname === LEGACY_ISO_PATH) {
      const headers = { Location: `${url.origin}${ISO_PATH}${url.search}`, "Cache-Control": "no-store" };
      return new Response(null, { status: 302, headers });
    }
    if (url.pathname !== ISO_PATH) return env.ASSETS.fetch(request);

    const iso = await loadIso(env, url);
    if (!iso) return new Response("ISO is not available.", { status: 404 });
    const total = Number(iso.size) || iso.parts.reduce((sum, part) => sum + Number(part.size || 0), 0);
    const range = parseRange(request.headers.get("Range"), total);
    const headers = new Headers({
      "Content-Type": "application/octet-stream",
      "Content-Disposition": `attachment; filename="${iso.filename || "tom-x86_64.iso"}"`,
      "Accept-Ranges": "bytes",
      "Cache-Control": "no-store",
      "Cloudflare-CDN-Cache-Control": "no-store",
    });
    if (!range) {
      headers.set("Content-Range", `bytes */${total}`);
      return new Response(null, { status: 416, headers });
    }
    const { start, end, status } = range;
    if (status === 206) headers.set("Content-Range", `bytes ${start}-${end}/${total}`);
    if (request.method === "HEAD") {
      headers.set("Content-Length", String(end - start + 1));
      return new Response(null, { status, headers });
    }

    const segments = [];
    let offset = 0;
    for (const part of iso.parts) {
      const partSize = Number(part.size);
      const partStart = offset;
      const partEnd = offset + partSize - 1;
      offset += partSize;
      if (partEnd < start || partStart > end) continue;
      const from = Math.max(start, partStart) - partStart;
      const to = Math.min(end, partEnd) - partStart;
      segments.push({ url: part.url, partSize, from, to });
    }

    const { readable, writable } = new FixedLengthStream(end - start + 1);
    const pump = (async () => {
      try {
        for (const segment of segments) {
          const needRange = segment.from > 0 || segment.to < segment.partSize - 1;
          const upstream = await fetch(segment.url, {
            headers: needRange ? { Range: `bytes=${segment.from}-${segment.to}` } : {},
            redirect: "follow",
          });
          const expected = needRange ? 206 : 200;
          if (upstream.status !== expected || !upstream.body) {
            throw new Error(`upstream ${upstream.status} (expected ${expected})`);
          }
          await upstream.body.pipeTo(writable, { preventClose: true });
        }
        await writable.close();
      } catch (error) {
        console.error("iso stream failed", error);
        await writable.abort(error).catch(() => {});
      }
    })();
    if (ctx && typeof ctx.waitUntil === "function") ctx.waitUntil(pump);
    return new Response(readable, { status, headers });
  },
};
