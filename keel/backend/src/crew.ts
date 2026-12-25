import type { Env } from "./index";
import { json } from "./ai";
import { apnsReady } from "./push";
import { addSpace, dropSpace, getJSON, pushPerson, type Device, type SpaceRef } from "./people";
import type { Role } from "./chat";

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
 *   GET  /crew/home                all your teams at once: people, channels, unread counts, tasks, events, changes
 *   POST /crew/dm                  { space, member }   a direct message with someone in one of your teams
 *   GET  /crew/spaces              the spaces you're in (synced across your devices)
 *   POST /crew/spaces              { id }   you created or joined this space (by link)
 *   DELETE /crew/spaces/:id        you left it
 *   POST /crew/invite              { space, code }   invite a crewmate (you must be in that space)
 *   GET  /crew/invites             invites waiting for you
 *   POST /crew/invites/:id         { accept }   join or say no
 */
type Profile = { name: string; code: string; findable: boolean; email?: string; since: number };
type Invite = { id: string; space: string; spaceName: string; from: string; at: number; role?: Role; channels?: string[] };
const CODE_CHARS = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";     // no 0/O, 1/I/L
const rid = (n = 8) => Array.from(crypto.getRandomValues(new Uint8Array(n)), (b) => b.toString(16).padStart(2, "0")).join("");
const clip = (s: string, n: number) => (s.length > n ? s.slice(0, n - 1) + "…" : s);

const team = (env: Env, id: string) => env.CHAT.get(env.CHAT.idFromName(id));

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
  await pushPerson(env, sub, { aps: { alert: { title: clip(title, 120), body: clip(body, 240) }, sound: "default", "thread-id": "crew" }, deeplink });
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
    const mine = (await getJSON<SpaceRef[]>(env, `cspaces:${me}`, [])).filter((s) => s.kind !== "dm");
    const seen = new Map<string, { code: string; name: string; spaces: string[] }>();
    for (const s of mine.slice(0, 40)) {
      for (const m of await team(env, s.id).people(s.id, me)) {
        if (m.sub === me) continue;
        const have = seen.get(m.sub);
        if (have) { have.spaces.push(s.id); continue; }
        const prof = await getJSON<Profile | null>(env, `crew:${m.sub}`, null);
        if (prof) seen.set(m.sub, { code: prof.code, name: prof.name, spaces: [s.id] });
      }
    }
    return json({ mates: [...seen.values()].sort((a, b) => a.name.localeCompare(b.name)) });
  }

  // Everything your teams have for you, in one go: people, channels, unread counts, tasks, events and what changed.
  if (p === "/crew/home" && req.method === "GET") {
    const mine = await getJSON<SpaceRef[]>(env, `cspaces:${me}`, []);
    const got = await Promise.all(mine.slice(0, 60).map(async (s) => ({ s, t: await team(env, s.id).home(s.id, me).catch(() => "error") })));
    const teams = got.filter((g) => g.t && g.t !== "error").map((g) => ({ ...(JSON.parse(g.t as string) as object), url: g.s.url }));
    // `missed`: teams that didn't answer this time, so the app keeps what it had instead of thinking you left.
    return json({ teams, missed: got.filter((g) => g.t === "error").map((g) => g.s.id) });
  }

  // A direct message: a team of two, only with someone you already share a team with.
  if (p === "/crew/dm" && req.method === "POST") {
    const b = (await req.json().catch(() => ({}))) as { space?: string; member?: string; name?: string };
    if (!/^[a-f0-9]{32}$/.test(b.space ?? "") || !/^[a-f0-9]{12}$/.test(b.member ?? "")) return json({ error: "bad request" }, 400);
    const other = await team(env, b.space!).resolve(b.space!, me, b.member!);
    if (!other || other.sub === me) return json({ error: "not found" }, 404);
    const mine = await profile(env, me, b.name);
    const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode("dm:" + [me, other.sub].sort().join(":")));
    const id = Array.from(new Uint8Array(hash).slice(0, 16), (x) => x.toString(16).padStart(2, "0")).join("");
    const url = `${base}/space/${id}`;
    if ((await team(env, id).openDM(id, { sub: me, name: mine.name }, other)).created) {
      await env.KEEL.put(`space:${id}`, JSON.stringify({ name: "Direct message", kind: "dm" }));
      await addSpace(env, other.sub, { id, name: mine.name, url, kind: "dm" });
    }
    const ref: SpaceRef = { id, name: other.name, url, kind: "dm" };
    await addSpace(env, me, ref);
    return json(ref);
  }

  if (p === "/crew/spaces") {
    if (req.method === "GET") {
      // Older versions of Keel don't know direct messages.
      const all = await getJSON<SpaceRef[]>(env, `cspaces:${me}`, []);
      return json({ spaces: url.searchParams.get("v") === "2" ? all : all.filter((s) => s.kind !== "dm") });
    }
    if (req.method === "POST") {
      const b = (await req.json().catch(() => ({}))) as { id?: string; name?: string };
      if (!b.id || !/^[a-f0-9]{32}$/.test(b.id)) return json({ error: "bad space" }, 400);
      const prof = await profile(env, me, b.name);
      if (!(await env.KEEL.get(`space:${b.id}`))) return json({ error: "not found" }, 404);
      const got = await team(env, b.id).joinByLink(b.id, me, prof.name);
      if (got.status === "no") return json({ error: "This team isn't open to join by link. Ask someone in it to invite you." }, 403);
      const ref = { id: b.id, name: got.name, url: `${base}/space/${b.id}` };
      await addSpace(env, me, ref);
      return json({ ...ref, pending: got.status === "pending" });
    }
  }
  const leave = p.match(/^\/crew\/spaces\/([a-f0-9]{32})$/);
  if (leave && req.method === "DELETE") {
    await dropSpace(env, me, leave[1]);
    await team(env, leave[1]).leave(leave[1], me, false, url.searchParams.get("v") === "2");
    return json({ ok: true });
  }

  if (p === "/crew/invite" && req.method === "POST") {
    const b = (await req.json().catch(() => ({}))) as { space?: string; code?: string; role?: string; channels?: string[] };
    if (!b.space || !/^[a-f0-9]{32}$/.test(b.space) || !b.code) return json({ error: "bad request" }, 400);
    if (!(await env.KEEL.get(`space:${b.space}`))) return json({ error: "not found" }, 404);
    const role: Role = b.role === "admin" || b.role === "guest" ? b.role : "member";
    const space = await team(env, b.space).mayInvite(b.space, me, role);
    if (!space.ok) return json({ error: "Ask an admin of this team to invite people." }, 403);
    const target = await env.KEEL.get(`crewcode:${normCode(b.code)}`);
    if (!target) return json({ error: "No crewmate has that code." }, 404);
    if (target === me) return json({ error: "That's your own code." }, 400);
    if (await team(env, b.space).has(b.space, target)) return json({ ok: true, already: true });
    const from = await profile(env, me);
    const waiting = await getJSON<Invite[]>(env, `cinv:${target}`, []);
    const channels = (Array.isArray(b.channels) ? b.channels : []).filter((c) => typeof c === "string").slice(0, 50);
    const have = waiting.find((i) => i.space === b.space);
    if (have) {
      // Asked again with another role or other channels: the invite that's waiting becomes that. Only an admin's word changes it.
      if (space.boss && ((have.role ?? "member") !== role || JSON.stringify(have.channels ?? []) !== JSON.stringify(channels))) {
        Object.assign(have, { role, channels, from: from.name, spaceName: space.name });
        await env.KEEL.put(`cinv:${target}`, JSON.stringify(waiting));
      }
    } else {
      const inv: Invite = { id: rid(), space: b.space, spaceName: space.name, from: from.name, at: Date.now(), role, channels };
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
    const space = (await env.KEEL.get(`space:${inv.space}`)) ? await team(env, inv.space).admit(inv.space, me, prof.name, inv.role ?? "member", inv.channels ?? []) : null;
    if (!space) return json({ error: "That team was deleted." }, 404);
    const ref = { id: inv.space, name: space.name, url: `${base}/space/${inv.space}` };
    await addSpace(env, me, ref);
    // Let the rest of the space know (only people in it, on their own devices).
    for (const sub of space.others.slice(0, 20)) {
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
    await team(env, s.id).leave(s.id, sub, true, true).catch(() => undefined);
  }
  for (const k of [`crew:${sub}`, `cpush:${sub}`, `cinv:${sub}`, `cspaces:${sub}`]) await env.KEEL.delete(k);
}
