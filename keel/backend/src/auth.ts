import { forgetGyms } from "./gyms";
import { deleteCrew } from "./crew";
import type { Env } from "./index";
import { json } from "./ai";

/**
 * Sign in with Apple. The app sends Apple's identity token; we check Apple's signature and claims,
 * then give the device its own access key (stored in KV) so Claude works without typing a code.
 * The first Apple Account to sign in owns the server (or set OWNER_APPLE_SUB). Anyone else signing in from the Keel
 * app (Apple only issues these tokens to people who have Keel installed: your TestFlight testers) becomes a member,
 * with their own private storage and AI allowance. Set MEMBERS_CLOSED=1 to go back to owner-only.
 */
const APPLE_ISSUER = "https://appleid.apple.com";
const BUNDLE_IDS = ["com.briangreenejr.keel"];

type JWK = { kid: string; kty: string; alg: string; n: string; e: string; use: string };

function b64urlToBytes(s: string): Uint8Array {
  const b64 = s.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((s.length + 3) % 4);
  const bin = atob(b64);
  return Uint8Array.from(bin, (c) => c.charCodeAt(0));
}

export async function verifyAppleToken(token: string): Promise<{ sub: string; email?: string } | null> {
  const parts = token.split(".");
  if (parts.length !== 3) return null;
  const header = JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[0]))) as { kid: string; alg: string };
  const payload = JSON.parse(new TextDecoder().decode(b64urlToBytes(parts[1]))) as {
    iss: string; aud: string; exp: number; sub: string; email?: string;
  };
  if (header.alg !== "RS256") return null;
  if (payload.iss !== APPLE_ISSUER || !BUNDLE_IDS.includes(payload.aud) || payload.exp * 1000 < Date.now()) return null;

  const keys = (await (await fetch("https://appleid.apple.com/auth/keys")).json()) as { keys: JWK[] };
  const jwk = keys.keys.find((k) => k.kid === header.kid);
  if (!jwk) return null;
  const key = await crypto.subtle.importKey("jwk", jwk as JsonWebKey, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["verify"]);
  const ok = await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, b64urlToBytes(parts[2]), new TextEncoder().encode(`${parts[0]}.${parts[1]}`));
  return ok ? { sub: payload.sub, email: payload.email } : null;
}

export async function handleAppleAuth(req: Request, env: Env): Promise<Response> {
  let body: { identityToken?: string; device?: string };
  try { body = await req.json(); } catch { return json({ error: "bad request" }, 400); }
  if (!body.identityToken) return json({ error: "missing token" }, 400);

  const who = await verifyAppleToken(body.identityToken);
  if (!who) return json({ error: "invalid sign in" }, 401);

  let owner = env.OWNER_APPLE_SUB || (await env.KEEL.get("owner_sub"));
  let claimed = false;
  if (!owner) {
    await env.KEEL.put("owner_sub", who.sub);      // first sign-in claims this server
    owner = who.sub;
    claimed = true;
  }
  const member = who.sub !== owner;
  if (member && env.MEMBERS_CLOSED === "1") return json({ error: "not the owner" }, 403);
  // Signing in again keeps what the owner already decided (Claude on the owner's key, first seen).
  const prev = member ? (JSON.parse((await env.KEEL.get(`member:${who.sub}`)) ?? "{}") as { email?: string; since?: number; ai?: boolean }) : {};
  if (member) await env.KEEL.put(`member:${who.sub}`, JSON.stringify({
    email: who.email ?? prev.email ?? "", device: (body.device ?? "").slice(0, 60), since: prev.since ?? Date.now(), ai: !!prev.ai,
  }));

  const bytes = crypto.getRandomValues(new Uint8Array(32));
  const token = "ks_" + Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
  await env.KEEL.put(`session:${token}`, JSON.stringify({ sub: who.sub, device: (body.device ?? "").slice(0, 60), at: Date.now() }));
  return json({ token, claimed, member, ai: member ? !!prev.ai : true });
}

/** Who a device key belongs to: the owner, or a member (by their Apple account id). */
export async function sessionUser(bearer: string | undefined, env: Env): Promise<{ sub: string; owner: boolean } | null> {
  if (!bearer || !bearer.startsWith("ks_")) return null;
  const raw = await env.KEEL.get(`session:${bearer}`);
  if (!raw) return null;
  const sub = (JSON.parse(raw) as { sub: string }).sub;
  const owner = env.OWNER_APPLE_SUB || (await env.KEEL.get("owner_sub"));
  return { sub, owner: sub === owner };
}

/** A storage key in this person's own space. The owner keeps the original keys (nothing moves for them). */
export function ns(uid: string, key: string): string {
  return uid === "owner" ? key : `u:${uid}:${key}`;
}

/** True when the bearer is a device key handed out by Sign in with Apple. */
export async function isSession(bearer: string | undefined, env: Env): Promise<boolean> {
  if (!bearer || !bearer.startsWith("ks_")) return false;
  return (await env.KEEL.get(`session:${bearer}`)) !== null;
}

/** Deletes the signed-in person's Keel account on this server: every device key issued to their Apple ID.
 *  (App Store rule: apps with sign-in must let people delete their account from inside the app.) */
export async function handleDeleteAccount(bearer: string | undefined, env: Env): Promise<Response> {
  if (!bearer || !bearer.startsWith("ks_")) return json({ error: "not signed in" }, 401);
  const raw = await env.KEEL.get(`session:${bearer}`);
  if (!raw) return json({ deleted: true });
  const sub = (JSON.parse(raw) as { sub: string }).sub;
  let cursor: string | undefined;
  do {
    const page = await env.KEEL.list({ prefix: "session:", cursor });
    for (const k of page.keys) {
      const v = await env.KEEL.get(k.name);
      if (v && (JSON.parse(v) as { sub: string }).sub === sub) await env.KEEL.delete(k.name);
    }
    cursor = page.list_complete ? undefined : page.cursor;
  } while (cursor);
  // Their gym equipment lists come out of the shared counts first.
  await forgetGyms(env, sub === (env.OWNER_APPLE_SUB || (await env.KEEL.get("owner_sub"))) ? "owner" : sub);
  // A member's account: only their own space goes (never the owner's).
  const owner = env.OWNER_APPLE_SUB || (await env.KEEL.get("owner_sub"));
  await deleteCrew(env, sub);
  if (sub !== owner) {
    await env.KEEL.delete(`member:${sub}`);
    const bid = await env.KEEL.get(`u:${sub}:booking:id`);
    if (bid) { await env.KEEL.delete(`book:${bid}`); await env.KEEL.delete(`book:${bid}:requests`); }
    let c: string | undefined;
    do {
      const pg = await env.KEEL.list({ prefix: `u:${sub}:`, cursor: c });
      for (const k of pg.keys) await env.KEEL.delete(k.name);
      c = pg.list_complete ? undefined : pg.cursor;
    } while (c);
    return json({ deleted: true });
  }
  // Everything else this server holds for you: the Claude connector's copy of your day, queued actions,
  // push addresses, your booking page and pending bookings, Claude connector sign-ins, and crash reports.
  for (const k of ["snapshot", "actions", "push:devices", "push:last", "push:jwt", "booking:requests"]) await env.KEEL.delete(k);
  const bid = await env.KEEL.get("booking:id");
  if (bid) await env.KEEL.delete(`book:${bid}`);
  await env.KEEL.delete("booking:id");
  for (const prefix of ["oauth:at:", "oauth:rt:", "oauth:client:", "oauth:code:", "diag:"]) {
    let c: string | undefined;
    do {
      const pg = await env.KEEL.list({ prefix, cursor: c });
      for (const k of pg.keys) await env.KEEL.delete(k.name);
      c = pg.list_complete ? undefined : pg.cursor;
    } while (c);
  }
  return json({ deleted: true });
}
