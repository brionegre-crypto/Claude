import { DurableObject } from "cloudflare:workers";
import type { Env } from "./index";
import { apnsReady, providerToken } from "./push";

/**
 * Messages in a shared space. One Durable Object per space keeps its conversation in order, so everyone sees a
 * message the moment it's sent (plain storage can show other people a message up to a minute late).
 *
 *   GET  /space/:id/chat?after=<n>   messages after n (newest 100 when n is 0), and the latest number
 *   POST /space/:id/chat             { by, text, item?, token? }  send; item is a task, note, list or checklist
 *   POST /space/:id/chat/watch       { token, sandbox, by }       alerts for this space on this device
 *
 * Projects in the same space, worked on by several people at once. Each change is one small operation (add a task,
 * set one field, move, delete) applied in order, so two people changing different things never undo each other.
 *   GET  /space/:id/projects                   the space's projects with counts
 *   POST /space/:id/projects                   { by, name, notes? }
 *   GET  /space/:id/projects/:pid?since=<rev>  the project, its tasks, who's here ({unchanged:true} if nothing new)
 *   POST /space/:id/projects/:pid/ops          { by, ops: [...] }   add / set / delete / move / rename / notes
 */
export type ChatItem = { kind: "task" | "note" | "list" | "checklist"; title: string; body?: string; items?: string[]; due?: string };
export type ChatMessage = { id: number; by: string; text: string; item?: ChatItem; at: number };

const TOPIC = "com.briangreenejr.keel";
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

function cleanItem(raw: unknown): ChatItem | undefined {
  if (!raw || typeof raw !== "object") return undefined;
  const r = raw as Record<string, unknown>;
  const kinds = ["task", "note", "list", "checklist"];
  if (typeof r.kind !== "string" || !kinds.includes(r.kind) || typeof r.title !== "string" || !r.title.trim()) return undefined;
  const item: ChatItem = { kind: r.kind as ChatItem["kind"], title: r.title.slice(0, 200) };
  if (typeof r.body === "string" && r.body) item.body = r.body.slice(0, 20_000);
  if (Array.isArray(r.items)) item.items = r.items.filter((x) => typeof x === "string").slice(0, 200).map((x) => (x as string).slice(0, 300));
  if (typeof r.due === "string" && /^\d{4}-\d{2}-\d{2}/.test(r.due)) item.due = r.due.slice(0, 30);
  return item;
}

export class SpaceChat extends DurableObject<Env> {
  private sql: SqlStorage;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`CREATE TABLE IF NOT EXISTS msg (id INTEGER PRIMARY KEY AUTOINCREMENT, by TEXT, text TEXT, item TEXT, at INTEGER)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS watcher (token TEXT PRIMARY KEY, sandbox INTEGER, by TEXT, at INTEGER)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS project (id TEXT PRIMARY KEY, name TEXT, notes TEXT, by TEXT, created INTEGER, updated INTEGER, rev INTEGER)`);
    this.sql.exec(`CREATE TABLE IF NOT EXISTS ptask (id TEXT PRIMARY KEY, project TEXT, title TEXT, status TEXT, assignee TEXT, due TEXT, notes TEXT, pos REAL, updated INTEGER, by TEXT)`);
  }

  private here = new Map<string, Map<string, number>>();     // project → name → last seen

  private present(pid: string, by?: string): string[] {
    let m = this.here.get(pid);
    if (!m) { m = new Map(); this.here.set(pid, m); }
    if (by) m.set(by.slice(0, 40), Date.now());
    const now = Date.now();
    for (const [n, t] of m) if (now - t > 15_000) m.delete(n);
    return [...m.keys()];
  }

  private projectState(pid: string, by?: string) {
    const p = this.sql.exec(`SELECT * FROM project WHERE id = ?`, pid).toArray()[0];
    if (!p) return null;
    const tasks = this.sql.exec(`SELECT * FROM ptask WHERE project = ? ORDER BY pos, updated`, pid).toArray().map((t) => ({
      id: t.id, title: t.title, status: t.status, assignee: t.assignee ?? "", due: t.due ?? "", notes: t.notes ?? "", pos: t.pos, updated: t.updated, by: t.by ?? "",
    }));
    return { id: p.id, name: p.name, notes: p.notes ?? "", by: p.by, created: p.created, updated: p.updated, rev: p.rev, tasks, viewers: this.present(pid, by) };
  }

  private async projects(req: Request, url: URL): Promise<Response> {
    const m = url.pathname.match(/\/projects(?:\/([a-f0-9]{16}))?(\/ops)?$/);
    if (!m) return json({ error: "not found" }, 404);
    const pid = m[1];
    if (!pid) {
      if (req.method === "GET") {
        const rows = this.sql.exec(`SELECT p.id, p.name, p.updated, p.rev,
            SUM(CASE WHEN t.status = 'todo' THEN 1 ELSE 0 END) AS todo,
            SUM(CASE WHEN t.status = 'doing' THEN 1 ELSE 0 END) AS doing,
            SUM(CASE WHEN t.status = 'done' THEN 1 ELSE 0 END) AS done
          FROM project p LEFT JOIN ptask t ON t.project = p.id GROUP BY p.id ORDER BY p.updated DESC`).toArray();
        return json(rows.map((r) => ({ id: r.id, name: r.name, updated: r.updated, rev: r.rev, todo: r.todo ?? 0, doing: r.doing ?? 0, done: r.done ?? 0 })));
      }
      if (req.method === "POST") {
        const b = (await req.json().catch(() => ({}))) as { by?: string; name?: string; notes?: string };
        const name = (b.name ?? "").trim().slice(0, 120);
        if (!name) return json({ error: "name the project" }, 400);
        const id = Array.from(crypto.getRandomValues(new Uint8Array(8)), (x) => x.toString(16).padStart(2, "0")).join("");
        const now = Date.now();
        this.sql.exec(`INSERT INTO project VALUES (?, ?, ?, ?, ?, ?, 1)`, id, name, (b.notes ?? "").slice(0, 10_000), (b.by ?? "").slice(0, 40), now, now);
        return json(this.projectState(id, b.by));
      }
      return json({ error: "not found" }, 404);
    }
    const exists = this.sql.exec(`SELECT rev FROM project WHERE id = ?`, pid).toArray()[0];
    if (!exists) return json({ error: "not found" }, 404);
    if (req.method === "GET") {
      const since = Number(url.searchParams.get("since") ?? 0);
      const by = url.searchParams.get("by") ?? undefined;
      if (since && since === exists.rev) return json({ unchanged: true, rev: exists.rev, viewers: this.present(pid, by) });
      return json(this.projectState(pid, by));
    }
    if (req.method === "POST" && m[2]) {
      const b = (await req.json().catch(() => ({}))) as { by?: string; ops?: Record<string, unknown>[] };
      const by = (b.by ?? "").slice(0, 40);
      const now = Date.now();
      const str = (v: unknown, n: number) => (typeof v === "string" ? v.slice(0, n) : "");
      for (const op of (b.ops ?? []).slice(0, 200)) {
        switch (op.op) {
          case "add": {
            const title = str(op.title, 300).trim();
            if (!title) break;
            const id = /^[A-Za-z0-9-]{8,40}$/.test(String(op.id ?? "")) ? String(op.id) : crypto.randomUUID();
            const max = (this.sql.exec(`SELECT MAX(pos) AS m FROM ptask WHERE project = ?`, pid).one().m as number | null) ?? 0;
            const status = ["todo", "doing", "done"].includes(String(op.status)) ? String(op.status) : "todo";
            this.sql.exec(`INSERT OR IGNORE INTO ptask VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`, id, pid, title, status, str(op.assignee, 40), str(op.due, 30), str(op.notes, 10_000), max + 1, now, by);
            break;
          }
          case "set": {
            const field = String(op.field);
            if (!["title", "status", "assignee", "due", "notes"].includes(field)) break;
            let value = str(op.value, field === "notes" ? 10_000 : 300);
            if (field === "status" && !["todo", "doing", "done"].includes(value)) break;
            if (field === "title" && !value.trim()) break;
            this.sql.exec(`UPDATE ptask SET ${field} = ?, updated = ?, by = ? WHERE id = ? AND project = ?`, value, now, by, String(op.id), pid);
            break;
          }
          case "move":
            if (typeof op.pos === "number") this.sql.exec(`UPDATE ptask SET pos = ?, updated = ?, by = ? WHERE id = ? AND project = ?`, op.pos, now, by, String(op.id), pid);
            break;
          case "delete":
            this.sql.exec(`DELETE FROM ptask WHERE id = ? AND project = ?`, String(op.id), pid);
            break;
          case "rename": {
            const name = str(op.name, 120).trim();
            if (name) this.sql.exec(`UPDATE project SET name = ? WHERE id = ?`, name, pid);
            break;
          }
          case "notes":
            this.sql.exec(`UPDATE project SET notes = ? WHERE id = ?`, str(op.notes, 10_000), pid);
            break;
          case "deleteProject":
            this.sql.exec(`DELETE FROM ptask WHERE project = ?`, pid);
            this.sql.exec(`DELETE FROM project WHERE id = ?`, pid);
            return json({ deleted: true });
        }
      }
      this.sql.exec(`UPDATE project SET rev = rev + 1, updated = ? WHERE id = ?`, now, pid);
      return json(this.projectState(pid, by));
    }
    return json({ error: "not found" }, 404);
  }

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url);
    if (url.pathname.includes("/projects")) return this.projects(req, url);
    if (url.pathname.endsWith("/watch") && req.method === "POST") {
      const b = (await req.json().catch(() => ({}))) as { token?: string; sandbox?: boolean; by?: string };
      if (!b.token || !/^[a-f0-9]{32,200}$/i.test(b.token)) return json({ error: "bad token" }, 400);
      this.sql.exec(`INSERT OR REPLACE INTO watcher VALUES (?, ?, ?, ?)`, b.token, b.sandbox ? 1 : 0, (b.by ?? "").slice(0, 40), Date.now());
      return json({ ok: true, alerts: apnsReady(this.env) });
    }
    if (req.method === "GET") {
      const after = Math.max(0, Number(url.searchParams.get("after") ?? 0) || 0);
      const rows = after > 0
        ? this.sql.exec(`SELECT * FROM msg WHERE id > ? ORDER BY id LIMIT 200`, after).toArray()
        : this.sql.exec(`SELECT * FROM (SELECT * FROM msg ORDER BY id DESC LIMIT 100) ORDER BY id`).toArray();
      const messages = rows.map((r) => this.row(r));
      const last = (this.sql.exec(`SELECT MAX(id) AS m FROM msg`).one().m as number | null) ?? 0;
      return json({ messages, last });
    }
    if (req.method === "POST") {
      const b = (await req.json().catch(() => ({}))) as { by?: string; text?: string; item?: unknown; token?: string };
      const by = (b.by ?? "").trim().slice(0, 40) || "Someone";
      const text = (b.text ?? "").slice(0, 4000);
      const item = cleanItem(b.item);
      if (!text.trim() && !item) return json({ error: "empty message" }, 400);
      const at = Date.now();
      const id = this.sql.exec(`INSERT INTO msg (by, text, item, at) VALUES (?, ?, ?, ?) RETURNING id`, by, text, item ? JSON.stringify(item) : null, at).one().id as number;
      // Keep the newest 2,000 messages per space.
      this.sql.exec(`DELETE FROM msg WHERE id <= ?`, id - 2000);
      const message: ChatMessage = { id, by, text, at, ...(item ? { item } : {}) };
      this.ctx.waitUntil(this.alert(message, b.token ?? "", url.searchParams.get("space") ?? "", url.searchParams.get("name") ?? "Shared space"));
      return json(message);
    }
    return json({ error: "not found" }, 404);
  }

  private row(r: Record<string, SqlStorageValue>): ChatMessage {
    const m: ChatMessage = { id: r.id as number, by: r.by as string, text: r.text as string, at: r.at as number };
    if (r.item) { try { m.item = JSON.parse(r.item as string) as ChatItem; } catch { /* skip a bad row */ } }
    return m;
  }

  /** A notification on everyone else's devices in this space. */
  private async alert(m: ChatMessage, senderToken: string, space: string, name: string): Promise<void> {
    if (!apnsReady(this.env)) return;
    const watchers = this.sql.exec(`SELECT token, sandbox FROM watcher WHERE token != ?`, senderToken).toArray();
    if (!watchers.length) return;
    const jwt = await providerToken(this.env);
    const what = m.item ? `sent ${m.item.kind === "checklist" ? "a checklist" : `a ${m.item.kind}`}: ${m.item.title}` : m.text;
    const body = JSON.stringify({
      aps: { alert: { title: name.slice(0, 60), body: `${m.by}: ${what}`.slice(0, 180) }, sound: "default", "thread-id": `space-${space}` },
      keel: "chat", space,
    });
    for (const w of watchers) {
      const host = w.sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
      const r = await fetch(`https://${host}/3/device/${w.token}`, {
        method: "POST",
        headers: { authorization: `bearer ${jwt}`, "apns-topic": TOPIC, "apns-push-type": "alert", "apns-priority": "10", "content-type": "application/json" },
        body,
      }).catch(() => null);
      if (r?.status === 410) this.sql.exec(`DELETE FROM watcher WHERE token = ?`, w.token);    // the app was removed from that device
    }
  }
}
