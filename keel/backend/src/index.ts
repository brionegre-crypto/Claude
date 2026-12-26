import { handleAI, json } from "./ai";
import { handleMCP } from "./mcp";
import { handleNotion, infoPage, privacyPage, termsPage } from "./notion";
import { handleAppleAuth, handleDeleteAccount, ns, sessionUser } from "./auth";
import { handleShare } from "./share";
import { handleTeam } from "./team";
import { handleBooking } from "./booking";
import { handlePush } from "./push";
import { handleSupport } from "./support";
import { handleRead } from "./read";
import { handleMembers } from "./members";
import { handleCrew } from "./crew";
import { handleGyms } from "./gyms";
import { SpaceChat } from "./chat";
import { SharedDoc } from "./doc";
export { SpaceChat, SharedDoc };
import { handleOAuth, mcpUser, mcpUnauthorized, newConnectCode } from "./oauth";

export interface Env {
  KEEL: KVNamespace;
  CHAT: DurableObjectNamespace<SpaceChat>;   // teams: people, channels, tasks and shared things (chat.ts)
  DOCS: DurableObjectNamespace<SharedDoc>;   // shared pages edited together (doc.ts)
  ANTHROPIC_API_KEY: string;
  KEEL_DEVICE_TOKEN: string;
  KEEL_MCP_TOKEN: string;
  DAILY_AI_LIMIT: string;
  NOTION_CLIENT_ID: string;      // public integration (Sign in with Notion)
  NOTION_CLIENT_SECRET: string;
  OWNER_APPLE_SUB?: string;      // optional: pin the owner's Apple account (otherwise the first sign-in claims it)
  MEMBERS_CLOSED?: string;       // "1": only the owner can sign in (otherwise every Keel tester can, each in their own space)
  MEMBER_AI_LIMIT?: string;      // daily Claude requests for each tester the owner turned on (default 40; see members.ts)
  APNS_KEY?: string;             // instant mail alerts (see push.ts)
  APNS_KEY_ID?: string;
  APNS_TEAM_ID?: string;
  PUSH_SECRET?: string;
  GMAIL_PUBSUB_TOPIC?: string;
  SUPPORT_EMAIL?: string;        // shown on /support
}

/**
 * Keel light backend (Cloudflare Worker — free tier covers personal use).
 *   GET  /health        Checks the device access code (no AI call).                       [device token]
 *   POST /v1/messages   AI proxy: holds the Claude key, routes model/effort, enforces a daily cap.   [device token]
 *   POST /snapshot      iPhone uploads a small JSON snapshot for the Claude connector.            [device token]
 *   GET  /actions       iPhone pulls actions Claude queued (add_task, start_focus), then clears. [device token]
 *   /r/new, /r/<id>.gif, /r/status   Read statuses for emails you choose to track (see read.ts).
 *   /team, /t/:id       Team boards: shared tasks with assignees, comments, @mentions, activity.   [link]
 *   GET  /members, POST /members/ai   Your testing group: who may use Claude on your key (see members.ts). [owner]
 *   /crew/*             Crewmates: invite people with their own Keel account to a shared space (see crew.ts). [Apple sign-in]
 *   GET  /me            Whether this signed-in device may use Claude on the server.            [device token]
 *   POST /connect/code  One-time code to connect your own Keel in your Claude app.             [device token]
 *   POST /mcp           Remote MCP server for Claude / Claude Duet custom connectors.             [MCP token]
 *   POST /push/*        Instant mail alerts: Gmail/Outlook notices → silent push to wake the app (see push.ts).
 *   /gyms               What each gym has, from the people who train there (see gyms.ts).          [device token]
 *   GET  /support       Support page and contact form (App Store Support URL).
 *   GET  /              Status page: what's set up, and the Notion redirect URI to copy.          [public]
 *   GET  /privacy /terms Pages Notion asks public integrations to link to.                       [public]
 *   /notion/start, /notion/callback, /notion/redeem, /notion/refresh   Sign in with Notion.     [public, see notion.ts]
 */
export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url);
    const bearer = req.headers.get("authorization")?.replace(/^Bearer /, "");
    // Never match when a secret is unset (undefined === undefined would otherwise let anyone in).
    const ownerCode = !!env.KEEL_DEVICE_TOKEN && bearer === env.KEEL_DEVICE_TOKEN;
    const who = ownerCode ? null : await sessionUser(bearer, env);
    const device = ownerCode || !!who;
    const isOwner = ownerCode || !!who?.owner;      // the owner's own devices, never a member's
    // Whose space this request uses: the owner's original keys, or a member's own ("u:<id>:…").
    const uid = ownerCode || who?.owner ? "owner" : (who?.sub ?? "owner");
    const mcp = !!env.KEEL_MCP_TOKEN && bearer === env.KEEL_MCP_TOKEN;

    if (req.method === "GET" && (url.pathname === "/" || url.pathname === "/setup")) return infoPage(req, env);
    if (req.method === "GET" && url.pathname === "/privacy") return privacyPage();
    if (req.method === "GET" && url.pathname === "/terms") return termsPage();
    if (url.pathname.startsWith("/notion/")) return handleNotion(req, env);
    if (url.pathname === "/auth/apple" && req.method === "POST") return handleAppleAuth(req, env);
    if (url.pathname === "/auth/account" && req.method === "DELETE") return handleDeleteAccount(bearer, env);
    if (url.pathname === "/support" || url.pathname === "/support/messages") {
      const r = await handleSupport(req, env, url, isOwner);
      if (r) return r;
    }
    if (url.pathname === "/me" || url.pathname.startsWith("/members")) {
      const r = await handleMembers(req, env, url, isOwner, uid, device);
      if (r) return r;
    }
    // Teams go by Apple account. The owner's access-code devices count as the owner's Apple account.
    const person = async () => who?.sub ?? (ownerCode ? (env.OWNER_APPLE_SUB || (await env.KEEL.get("owner_sub"))) : null);
    if (url.pathname.startsWith("/crew")) {
      const me = await person();
      const r = await handleCrew(req, env, url, me);
      if (r) return r;
    }
    if (url.pathname === "/gyms") return handleGyms(req, env, url, device, uid);
    if (url.pathname.startsWith("/push/")) {
      const r = await handlePush(req, env, url, device);
      if (r) return r;
    }
    if (/^\/(booking|b)(\/|$)/.test(url.pathname)) {
      const r = await handleBooking(req, env, url, device, uid);
      if (r) return r;
    }
    if (/^\/r(\/|$)/.test(url.pathname)) return handleRead(req, env, url, device);     // read statuses (opt-in)
    if (/^\/(team|t|join)(\/|$)/.test(url.pathname)) {
      const r = await handleTeam(req, env, url, device);
      if (r) return r;
    }
    if (/^\/(share|l|publish|p|diagnostics|space|spage)(\/|$)/.test(url.pathname)) {
      const r = await handleShare(req, env, url, device, await person());
      if (r) return r;
    }

    // Lets the app check its access code without spending AI credits.
    if (url.pathname === "/health") {
      return device ? json({ ok: true }) : unauthorized();
    }
    if (url.pathname === "/v1/messages" && req.method === "POST") {
      return device ? handleAI(req, env, uid) : unauthorized();
    }
    if (url.pathname === "/snapshot" && req.method === "POST") {
      if (!device) return unauthorized();
      await env.KEEL.put(ns(uid, "snapshot"), await req.text());
      return json({ ok: true });
    }
    if (url.pathname === "/actions" && req.method === "GET") {
      if (!device) return unauthorized();
      const actions = (await env.KEEL.get(ns(uid, "actions"))) ?? "[]";
      if (actions !== "[]") await env.KEEL.put(ns(uid, "actions"), "[]");      // nothing waiting: nothing to write
      return new Response(actions, { headers: { "content-type": "application/json" } });
    }
    // The Keel app asks for a one-time code to connect this person's own Keel in their Claude app.
    if (url.pathname === "/connect/code" && req.method === "POST") {
      if (!device) return unauthorized();
      return json({ code: await newConnectCode(env, uid), expiresIn: 900, server: `${url.origin}/mcp` });
    }
    // Claude connector: signed in through OAuth (oauth.ts), or with the KEEL_MCP_TOKEN directly.
    if (url.pathname.startsWith("/.well-known/") || url.pathname.startsWith("/oauth/") || (url.pathname === "/mcp" && req.method === "OPTIONS")) {
      const r = await handleOAuth(req, env, url);
      if (r) return r;
    }
    if (url.pathname === "/mcp") {
      const mcpUid = mcp ? "owner" : await mcpUser(bearer, env);
      if (!mcpUid) return mcpUnauthorized(url);
      if (req.method !== "POST") return new Response(null, { status: 405, headers: { allow: "POST", "access-control-allow-origin": "*" } });
      const r = await handleMCP(req, env, mcpUid);
      const h = new Headers(r.headers); h.set("access-control-allow-origin", "*");
      return new Response(r.body, { status: r.status, headers: h });
    }
    return json({ error: "not found" }, 404);
  },
};

const unauthorized = () => json({ error: "unauthorized" }, 401);
