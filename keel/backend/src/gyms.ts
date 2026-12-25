import type { Env } from "./index";
import { json } from "./ai";
import { ns } from "./auth";

/**
 * What each gym has, built up by the people who train there.
 *   GET  /gyms?key=<place>   The equipment most people report for a gym, and how many lists it comes from. [device token]
 *   POST /gyms               Your list for a gym: { key, name, gear: [...] }. One per person; sending again replaces it. [device token]
 *                            Without gear it only looks up; with remove: true it takes your list back out (the app
 *                            asks this way). DELETE /gyms?key=<place> does the same.
 * Only counts are kept with the gym. Your own list sits in your own space, so deleting your account removes it.
 */
interface Place { name: string; n: number; yes: Record<string, number> }

const KEY = /^[\p{L}\p{N}]{2,60}@-?\d{1,2}\.\d{3},-?\d{1,3}\.\d{3}$/u;
const CODE = /^[a-zA-Z]{2,24}$/;

const seen = (p: Place | null) => p && p.n > 0
  ? { gear: Object.keys(p.yes).filter((k) => p.yes[k] * 2 > p.n), lists: p.n }
  : { gear: [], lists: 0 };

const count = (p: Place, gear: string[], by: 1 | -1) => {
  p.n = Math.max(0, p.n + by);
  for (const g of gear) {
    const c = (p.yes[g] ?? 0) + by;
    if (c > 0) p.yes[g] = c; else delete p.yes[g];
  }
};

export async function handleGyms(req: Request, env: Env, url: URL, device: boolean, uid: string): Promise<Response> {
  if (!device) return json({ error: "unauthorized" }, 401);
  let body: { key?: unknown; name?: unknown; gear?: unknown; remove?: unknown } = {};
  if (req.method === "POST") {
    try { body = (await req.json()) as typeof body; } catch { return json({ error: "bad request" }, 400); }
  }
  const key = String((req.method === "POST" ? body.key : url.searchParams.get("key")) ?? "").toLowerCase();
  if (!KEY.test(key)) return json({ error: "bad key" }, 400);
  const at = `gym:${key}`, mine = ns(uid, `gymlist:${key}`);
  const place = await env.KEEL.get<Place>(at, "json");
  if (req.method !== "GET" && req.method !== "POST" && req.method !== "DELETE") return json({ error: "method" }, 405);
  const remove = req.method === "DELETE" || body.remove === true;
  if (!remove && body.gear === undefined) return json(seen(place));

  const next: Place = place ?? { name: "", n: 0, yes: {} };
  const before = await env.KEEL.get<string[]>(mine, "json");
  if (before) count(next, before, -1);
  if (!remove) {
    if (!Array.isArray(body.gear)) return json({ error: "bad request" }, 400);
    const gear = [...new Set(body.gear.filter((g): g is string => typeof g === "string" && CODE.test(g)))].slice(0, 80);
    count(next, gear, 1);
    next.name = next.name || String(body.name ?? "").slice(0, 80);
    await env.KEEL.put(mine, JSON.stringify(gear));
  } else if (before) await env.KEEL.delete(mine);
  if (next.n > 0) await env.KEEL.put(at, JSON.stringify(next)); else if (place) await env.KEEL.delete(at);
  return json(seen(next));
}

/** Every list this person sent, taken back out of the counts. */
export async function forgetGyms(env: Env, uid: string): Promise<void> {
  const prefix = ns(uid, "gymlist:");
  let cursor: string | undefined;
  do {
    const page = await env.KEEL.list({ prefix, cursor });
    for (const k of page.keys) {
      const at = `gym:${k.name.slice(prefix.length)}`;
      const [mine, place] = [await env.KEEL.get<string[]>(k.name, "json"), await env.KEEL.get<Place>(at, "json")];
      if (mine && place) {
        count(place, mine, -1);
        if (place.n > 0) await env.KEEL.put(at, JSON.stringify(place)); else await env.KEEL.delete(at);
      }
      await env.KEEL.delete(k.name);
    }
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
}
