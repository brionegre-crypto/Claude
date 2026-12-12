import type { Env } from "./index";
import { json } from "./ai";

/**
 * Your testing group: people who signed in to Keel with their own Apple ID (each in their own private space).
 * Claude on your key is off for everyone until you turn it on for a person, so someone who installs Keel from the
 * App Store later never uses it. Each person you turn on gets their own daily allowance (MEMBER_AI_LIMIT, default 40).
 *   GET  /members        (owner) everyone who has signed in: email, device, since, Claude on or off, used today
 *   POST /members/ai     (owner) { id, on } for one person, or { all: true, on } for everyone signed in now
 *   GET  /me             (any signed-in device) { member, ai }: whether this device may use Claude on the server
 */
export type Member = { email: string; device: string; since: number; ai?: boolean };

export function memberLimit(env: Env): number {
  const n = Number(env.MEMBER_AI_LIMIT);
  return n > 0 ? n : 40;
}

export async function memberAI(env: Env, sub: string): Promise<boolean> {
  const raw = await env.KEEL.get(`member:${sub}`);
  return !!raw && (JSON.parse(raw) as Member).ai === true;
}

export async function handleMembers(req: Request, env: Env, url: URL, owner: boolean, uid: string, device: boolean): Promise<Response | null> {
  const p = url.pathname;
  if (p === "/me" && req.method === "GET") {
    if (!device) return json({ error: "unauthorized" }, 401);
    return json(uid === "owner" ? { member: false, ai: true } : { member: true, ai: await memberAI(env, uid) });
  }
  if (p !== "/members" && p !== "/members/ai") return null;
  if (!owner) return json({ error: "unauthorized" }, 401);
  if (p === "/members" && req.method === "GET") {
    const day = new Date().toISOString().slice(0, 10);
    const out: (Member & { id: string; used: number })[] = [];
    let cursor: string | undefined;
    do {
      const page = await env.KEEL.list({ prefix: "member:", cursor });
      for (const k of page.keys) {
        const raw = await env.KEEL.get(k.name);
        if (!raw) continue;
        const id = k.name.slice("member:".length);
        const used = Number((await env.KEEL.get(`u:${id}:quota:${day}`)) ?? 0);
        out.push({ ...(JSON.parse(raw) as Member), id, used });
      }
      cursor = page.list_complete ? undefined : page.cursor;
    } while (cursor);
    out.sort((a, b) => b.since - a.since);
    return json({ members: out, limit: memberLimit(env) });
  }
  if (p === "/members/ai" && req.method === "POST") {
    const b = (await req.json().catch(() => ({}))) as { id?: string; all?: boolean; on?: boolean };
    const on = b.on === true;
    const ids: string[] = [];
    if (b.all) {
      let cursor: string | undefined;
      do {
        const page = await env.KEEL.list({ prefix: "member:", cursor });
        ids.push(...page.keys.map((k) => k.name.slice("member:".length)));
        cursor = page.list_complete ? undefined : page.cursor;
      } while (cursor);
    } else if (b.id && /^[A-Za-z0-9._-]{1,200}$/.test(b.id)) {
      ids.push(b.id);
    } else {
      return json({ error: "bad request" }, 400);
    }
    let changed = 0;
    for (const id of ids) {
      const raw = await env.KEEL.get(`member:${id}`);
      if (!raw) continue;
      const m = JSON.parse(raw) as Member;
      m.ai = on;
      await env.KEEL.put(`member:${id}`, JSON.stringify(m));
      changed++;
    }
    return json({ ok: true, changed });
  }
  return json({ error: "not found" }, 404);
}
