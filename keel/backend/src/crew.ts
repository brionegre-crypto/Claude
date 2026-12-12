import type { Env } from "./index";
import { json } from "./ai";
import { apnsReady, providerToken } from "./push";

/**
 * Crewmates: people with their own Keel account (Sign in with Apple) on this server. You invite a crewmate to a
 * shared space; they get a notification and choose to join. Nobody sees anything of yours except the spaces they
 * were invited to and accepted. Search only finds people who turned on "Let crewmates find me", or anyone whose
 * crew code you were given.
 *
 *   GET  /crew/me                  your profile { name, code, findable } (made on first use)
 *   POST /crew/me                  { name?, findable? }
 *   POST /crew/push                { token, sandbox }   this device gets invite alerts
 *   POST /crew/find                { q }   by crew code (anyone), or name / email (only people who chose to be findable)
 *   GET  /crew/mates               people you already share a space with
 *   GET  /crew/spaces              the spaces you're in (synced across your devices)
 *   POST /crew/spaces              { id }   you created or joined this space (by link)
 *   DELETE /crew/spaces/:id        you left it
 *   POST /crew/invite              { space, code }   invite a crewmate (you must be in that space)
 *   GET  /crew/invites             invites waiting for you
 *   POST /crew/invites/:id         { accept }   join or say no
 */
type Profile = { name: string; code: string; findable: boolean; email?: string; since: number };
type Invite = { id: string; space: string; spaceName: string; from: string; at: number };
type SpaceRef = { id: string; name: string; url: string };
type Space = { name: string; members: string[]; crew?: string[] };
type Device = { token: string; sandbox: boolean; at: number };

const TOPIC = "com.briangreenejr.keel";
const CODE_CHARS = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";     // no 0/O, 1/I/L
const rid = (n = 8) => Array.from(crypto.getRandomValues(new Uint8Array(n)), (b) => b.toString(16).padStart(2, "0")).join("");
const clip = (s: string, n: number) => (s.length > n ? s.slice(0, n - 1) + "…" : s);

async function getJSON<T>(env: Env, key: string, fallback: T): Promise<T> {
  return ((await env.KEEL.get(key, "json")) as T | null) ?? fallback;
}

async function profile(env: Env, sub: string, name?: string): Promise<Profile> {
  const have = await getJSON<Profile | null>(env, `crew:${sub}`, null);
  if (have) {
    if (name && name !== have.name) { have.name = name; await env.KEEL.put(`crew:${sub}`, JSON.stringify(have)); }
    return have;
  }
  let code = "";
  for (let i = 0; i < 8; i++) {
    const bytes = crypto.getRandomValues(new Uint8Array(6));
    code = Array.from(bytes, (b) => CODE_CHARS[b % CODE_CHARS.length]).join("");
    if (!(await env.KEEL.get(`crewcode:${code}`))) break;
  }
  const member = await getJSON<{ email?: string } | null>(env, `member:${sub}`, null);
  const p: Profile = { name: (name ?? "").slice(0, 40) || "Crewmate", code, findable: false, email: member?.email || undefined, since: Date.now() };
  await env.KEEL.put(`crewcode:${code}`, sub);
  await env.KEEL.put(`crew:${sub}`, JSON.stringify(p));
  return p;
}

const normCode = (s: string) => s.toUpperCase().replace(/^KEEL-?/, "").replace(/[^A-Z0-9]/g, "");

async function alert(env: Env, sub: string, title: string, body: string, deeplink: string): Promise<void> {
  if (!apnsReady(env)) return;
  const devices = await getJSON<Device[]>(env, `cpush:${sub}`, []);
  if (!devices.length) return;
  const jwt = await providerToken(env);
  const keep: Device[] = [];
  for (const d of devices) {
    const host = d.sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const r = await fetch(`https://${host}/3/device/${d.token}`, {
      method: "POST",
      headers: { authorization: `bearer ${jwt}`, "apns-topic": TOPIC, "apns-push-type": "alert", "apns-priority": "10", "content-type": "application/json" },
      body: JSON.stringify({ aps: { alert: { title: clip(title, 120), body: clip(body, 240) }, sound: "default", "thread-id": "crew" }, deeplink }),
    }).catch(() => null);
    if (r?.status !== 410) keep.push(d);
  }
  if (keep.length !== devices.length) await env.KEEL.put(`cpush:${sub}`, JSON.stringify(keep));
}

async function addSpace(env: Env, sub: string, ref: SpaceRef): Promise<void> {
  const mine = await getJSON<SpaceRef[]>(env, `cspaces:${sub}`, []);
  await env.KEEL.put(`cspaces:${sub}`, JSON.stringify([ref, ...mine.filter((s) => s.id !== ref.id)].slice(0, 100)));
}

/** Adds this person to the space's crew (who may invite, and who counts as a crewmate). */
async function joinSpace(env: Env, id: string, sub: string, name: string): Promise<Space | null> {
  const raw = await env.KEEL.get(`space:${id}`);
  if (!raw) return null;
  const space = JSON.parse(raw) as Space;
  space.crew = space.crew ?? [];
  let changed = false;
  if (!space.crew.includes(sub) && space.crew.length < 50) { space.crew.push(sub); changed = true; }
  const n = name.slice(0, 40);
  if (n && !space.members.includes(n) && space.members.length < 50) { space.members.push(n); changed = true; }
  if (changed) await env.KEEL.put(`space:${id}`, JSON.stringify(space));
  return space;
}

export async function handleCrew(req: Request, env: Env, url: URL, me: string | null): Promise<Response | null> {
  const p = url.pathname;
  if (!p.startsWith("/crew")) return null;
  if (!me) return json({ error: "Sign in with Apple in Keel to use crewmates." }, 401);
  const base = url.origin;

  if (p === "/crew/me") {
    if (req.method === "GET") return json(await profile(env, me, url.searchParams.get("name") ?? undefined));
    if (req.method === "POST") {
      const b = (await req.json().catch(() => ({}))) as { name?: string; findable?: boolean };
      const prof = await profile(env, me, b.name?.trim().slice(0, 40) || undefined);
      if (typeof b.findable === "boolean") { prof.findable = b.findable; await env.KEEL.put(`crew:${me}`, JSON.stringify(prof)); }
      return json(prof);
    }
  }

  if (p === "/crew/push" && req.method === "POST") {
    const b = (await req.json().catch(() => ({}))) as { token?: string; sandbox?: boolean };
    if (!b.token || !/^[a-f0-9]{32,200}$/i.test(b.token)) return json({ error: "bad token" }, 400);
    const list = await getJSON<Device[]>(env, `cpush:${me}`, []);
    const next = [{ token: b.token, sandbox: !!b.sandbox, at: Date.now() }, ...list.filter((d) => d.token !== b.token)].slice(0, 10);
    await env.KEEL.put(`cpush:${me}`, JSON.stringify(next));
    return json({ ok: true, ready: apnsReady(env) });
  }

  if (p === "/crew/find" && req.method === "POST") {
    const q = String(((await req.json().catch(() => ({}))) as { q?: string }).q ?? "").trim().slice(0, 80);
    const out: { code: string; name: string }[] = [];
    const code = normCode(q);
    if (code.length === 6) {
      const sub = await env.KEEL.get(`crewcode:${code}`);
      const prof = sub && sub !== me ? await getJSON<Profile | null>(env, `crew:${sub}`, null) : null;
      if (prof) out.push({ code: prof.code, name: prof.name });
    }
    if (!out.length && q.length >= 2) {
      const lower = q.toLowerCase();
      let cursor: string | undefined;
      do {
        const page = await env.KEEL.list({ prefix: "crew:", cursor });
        for (const k of page.keys) {
          if (k.name === `crew:${me}` || out.length >= 10) continue;
          const prof = await getJSON<Profile | null>(env, k.name, null);
          if (!prof?.findable) continue;
          const hit = lower.includes("@") ? prof.email?.toLowerCase() === lower : prof.name.toLowerCase().includes(lower);
          if (hit) out.push({ code: prof.code, name: prof.name });
        }
        cursor = page.list_complete || out.length >= 10 ? undefined : page.cursor;
      } while (cursor);
    }
    return json({ people: out });
  }

  if (p === "/crew/mates" && req.method === "GET") {
    const mine = await getJSON<SpaceRef[]>(env, `cspaces:${me}`, []);
    const seen = new Map<string, { code: string; name: string; spaces: string[] }>();
    for (const s of mine.slice(0, 40)) {
      const space = await getJSON<Space | null>(env, `space:${s.id}`, null);
      for (const sub of space?.crew ?? []) {
        if (sub === me) continue;
        const have = seen.get(sub);
        if (have) { have.spaces.push(s.id); continue; }
        const prof = await getJSON<Profile | null>(env, `crew:${sub}`, null);
        if (prof) seen.set(sub, { code: prof.code, name: prof.name, spaces: [s.id] });
      }
    }
    return json({ mates: [...seen.values()].sort((a, b) => a.name.localeCompare(b.name)) });
  }

  if (p === "/crew/spaces") {
    if (req.method === "GET") return json({ spaces: await getJSON<SpaceRef[]>(env, `cspaces:${me}`, []) });
    if (req.method === "POST") {
      const b = (await req.json().catch(() => ({}))) as { id?: string; name?: string };
      if (!b.id || !/^[a-f0-9]{32}$/.test(b.id)) return json({ error: "bad space" }, 400);
      const prof = await profile(env, me, b.name);
      const space = await joinSpace(env, b.id, me, prof.name);
      if (!space) return json({ error: "not found" }, 404);
      const ref = { id: b.id, name: space.name, url: `${base}/space/${b.id}` };
      await addSpace(env, me, ref);
      return json(ref);
    }
  }
  const leave = p.match(/^\/crew\/spaces\/([a-f0-9]{32})$/);
  if (leave && req.method === "DELETE") {
    const mine = await getJSON<SpaceRef[]>(env, `cspaces:${me}`, []);
    await env.KEEL.put(`cspaces:${me}`, JSON.stringify(mine.filter((s) => s.id !== leave[1])));
    const space = await getJSON<Space | null>(env, `space:${leave[1]}`, null);
    if (space?.crew?.includes(me)) {
      space.crew = space.crew.filter((s) => s !== me);
      await env.KEEL.put(`space:${leave[1]}`, JSON.stringify(space));
    }
    return json({ ok: true });
  }

  if (p === "/crew/invite" && req.method === "POST") {
    const b = (await req.json().catch(() => ({}))) as { space?: string; code?: string };
    if (!b.space || !/^[a-f0-9]{32}$/.test(b.space) || !b.code) return json({ error: "bad request" }, 400);
    const space = await getJSON<Space | null>(env, `space:${b.space}`, null);
    if (!space) return json({ error: "not found" }, 404);
    if (!(space.crew ?? []).includes(me)) return json({ error: "Only people in this space can invite to it." }, 403);
    const target = await env.KEEL.get(`crewcode:${normCode(b.code)}`);
    if (!target) return json({ error: "No crewmate has that code." }, 404);
    if (target === me) return json({ error: "That's your own code." }, 400);
    if ((space.crew ?? []).includes(target)) return json({ ok: true, already: true });
    const from = await profile(env, me);
    const waiting = await getJSON<Invite[]>(env, `cinv:${target}`, []);
    if (!waiting.some((i) => i.space === b.space)) {
      const inv: Invite = { id: rid(), space: b.space, spaceName: space.name, from: from.name, at: Date.now() };
      await env.KEEL.put(`cinv:${target}`, JSON.stringify([inv, ...waiting].slice(0, 50)));
      await alert(env, target, "Invite to join " + space.name, `${from.name} invited you to ${space.name}. Tap to join.`, "com.keel.app://messages");
    }
    return json({ ok: true });
  }

  if (p === "/crew/invites" && req.method === "GET") {
    return json({ invites: await getJSON<Invite[]>(env, `cinv:${me}`, []) });
  }
  const im = p.match(/^\/crew\/invites\/([a-f0-9]{16})$/);
  if (im && req.method === "POST") {
    const b = (await req.json().catch(() => ({}))) as { accept?: boolean; name?: string };
    const waiting = await getJSON<Invite[]>(env, `cinv:${me}`, []);
    const inv = waiting.find((i) => i.id === im[1]);
    if (!inv) return json({ error: "That invite isn't waiting anymore." }, 404);
    await env.KEEL.put(`cinv:${me}`, JSON.stringify(waiting.filter((i) => i.id !== inv.id)));
    if (!b.accept) return json({ ok: true });
    const prof = await profile(env, me, b.name);
    const space = await joinSpace(env, inv.space, me, prof.name);
    if (!space) return json({ error: "That space was deleted." }, 404);
    const ref = { id: inv.space, name: space.name, url: `${base}/space/${inv.space}` };
    await addSpace(env, me, ref);
    // Let the rest of the space know (only people in it, on their own devices).
    for (const sub of (space.crew ?? []).filter((s) => s !== me).slice(0, 20)) {
      await alert(env, sub, space.name, `${prof.name} joined ${space.name}.`, "com.keel.app://messages");
    }
    return json(ref);
  }
  return json({ error: "not found" }, 404);
}

/** Deleting an account: their crew profile, code, invites, alert devices and space list go too. */
export async function deleteCrew(env: Env, sub: string): Promise<void> {
  const prof = await getJSON<Profile | null>(env, `crew:${sub}`, null);
  if (prof) await env.KEEL.delete(`crewcode:${prof.code}`);
  for (const s of await getJSON<SpaceRef[]>(env, `cspaces:${sub}`, [])) {
    const space = await getJSON<Space | null>(env, `space:${s.id}`, null);
    if (space?.crew?.includes(sub)) {
      space.crew = space.crew.filter((x) => x !== sub);
      await env.KEEL.put(`space:${s.id}`, JSON.stringify(space));
    }
  }
  for (const k of [`crew:${sub}`, `cpush:${sub}`, `cinv:${sub}`, `cspaces:${sub}`]) await env.KEEL.delete(k);
}
