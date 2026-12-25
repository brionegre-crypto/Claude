import { DurableObject } from "cloudflare:workers";
import type { Env } from "./index";
import { apnsReady } from "./push";
import { addSpace, dropSpace, getJSON, pushAll, pushPerson } from "./people";

/**
 * A team (earlier: a shared space). One Durable Object per team holds who is in it, its channels and messages, its
 * tasks and projects, and everything shared with it, so a change (above all: removing someone) counts at once.
 *
 * Who you are comes from your Keel sign-in, checked in index.ts and passed on in `x-keel-me`; the name a request
 * claims for itself is ignored. Direct messages are a team of two.
 *
 * Teams made before this worked for anyone who had the link. They keep doing so for older versions of Keel until
 * everyone in them has opened the new one (or an owner locks it); from then on only members get in.
 *
 *   GET  /space/:id?v=2                 the team as you see it: people, channels with unread counts, settings
 *   POST /space/:id/settings            { name?, invite?, channels?, link?, goal?, lock? }           admins
 *   POST /space/:id/me                  { notify?, share?, health? }                                your own choices
 *   POST /space/:id/people/:uid         { role?, channels?, approve?, remove? }                      admins
 *   POST /space/:id/channels            { name, private?, people? }
 *   POST /space/:id/channels/:cid       { name?, people?, delete? }
 *   GET  /space/:id/chat?channel&since  messages changed after `since` (sent, edited, deleted, reacted or replied to)
 *   GET  /space/:id/chat?thread=<n>     one message and its replies
 *   POST /space/:id/chat                { channel?, thread?, text, item?, mentions? }
 *   POST /space/:id/chat/:n             { react? , text?, delete? }
 *   POST /space/:id/read                { channel, last }
 *   GET|POST /space/:id/items[/:iid]    notes, events, workouts, routines, meals, meetings, lists and files
 *   POST /space/:id/file?name&type      the file itself (up to 10 MB);  GET /space/:id/file/:iid
 *   GET|POST /space/:id/train           this week's workouts together
 *   /space/:id/projects…                projects and tasks (each change is one small step, applied in order)
 * Without v=2 the older routes answer the way older versions of Keel expect.
 */
export type Role = "owner" | "admin" | "member" | "guest";
type Item = { kind: string; title: string; body?: string; items?: string[]; due?: string; ref?: string; project?: string; who?: string; data?: unknown };
type Row = Record<string, SqlStorageValue>;
/** Whoever is asking. `sub` is null for an older Keel using the link of a team that isn't locked yet. */
type Me = { sub: string | null; uid: string; name: string; role: Role | "link"; channels: string[] | null };

const KINDS = ["task", "note", "list", "checklist", "event", "workout", "routine", "meal", "meeting", "project", "file"];
const OLD_KINDS = ["task", "note", "list", "checklist"];
export const TASKS = "0000000000000000";            // the team's own task list, kept as a project everyone has
const MAX_FILE = 10 * 1024 * 1024, MAX_FILES = 200 * 1024 * 1024, CHUNK = 1024 * 1024;
const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });
const no = (why: string, status = 403) => json({ error: why }, status);
const hex = (n: number) => Array.from(crypto.getRandomValues(new Uint8Array(n)), (x) => x.toString(16).padStart(2, "0")).join("");
const str = (v: unknown, n: number) => (typeof v === "string" ? v.slice(0, n) : "");
const list = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === "string").slice(0, 200) : []);
const parse = <T>(v: unknown, fallback: T): T => { try { return typeof v === "string" && v ? (JSON.parse(v) as T) : fallback; } catch { return fallback; } };

export function cleanItem(raw: unknown): Item | undefined {
  if (!raw || typeof raw !== "object") return undefined;
  const r = raw as Record<string, unknown>;
  const title = str(r.title, 200).trim();
  if (typeof r.kind !== "string" || !KINDS.includes(r.kind) || !title) return undefined;
  const item: Item = { kind: r.kind, title };
  if (str(r.body, 1)) item.body = str(r.body, 20_000);
  if (Array.isArray(r.items)) item.items = list(r.items).map((x) => x.slice(0, 300));
  if (typeof r.due === "string" && /^\d{4}-\d{2}-\d{2}/.test(r.due)) item.due = r.due.slice(0, 30);
  if (/^[A-Za-z0-9-]{6,40}$/.test(str(r.ref, 40))) item.ref = str(r.ref, 40);
  if (/^[a-f0-9]{12}$/.test(str(r.who, 12))) item.who = str(r.who, 12);
  if (/^[a-f0-9]{16}$/.test(str(r.project, 16))) item.project = str(r.project, 16);
  if (r.data !== undefined && JSON.stringify(r.data).length <= 60_000) item.data = r.data;
  return item;
}

export class SpaceChat extends DurableObject<Env> {
  private sql: SqlStorage;
  private here = new Map<string, Map<string, number>>();     // project → name → last seen
  private id = "";

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    ctx.blockConcurrencyWhile(async () => this.tables());
  }

  private tables() {
    const q = (s: string) => this.sql.exec(s);
    q(`CREATE TABLE IF NOT EXISTS msg (id INTEGER PRIMARY KEY AUTOINCREMENT, by TEXT, text TEXT, item TEXT, at INTEGER)`);
    q(`CREATE TABLE IF NOT EXISTS watcher (token TEXT PRIMARY KEY, sandbox INTEGER, by TEXT, at INTEGER)`);
    q(`CREATE TABLE IF NOT EXISTS project (id TEXT PRIMARY KEY, name TEXT, notes TEXT, by TEXT, created INTEGER, updated INTEGER, rev INTEGER)`);
    q(`CREATE TABLE IF NOT EXISTS ptask (id TEXT PRIMARY KEY, project TEXT, title TEXT, status TEXT, assignee TEXT, due TEXT, notes TEXT, pos REAL, updated INTEGER, by TEXT)`);
    q(`CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT)`);
    q(`CREATE TABLE IF NOT EXISTS member (sub TEXT PRIMARY KEY, uid TEXT UNIQUE, name TEXT, role TEXT, status TEXT, channels TEXT, notify TEXT, share TEXT, health TEXT, joined INTEGER, seen INTEGER, v2 INTEGER)`);
    q(`CREATE TABLE IF NOT EXISTS channel (id TEXT PRIMARY KEY, name TEXT, private INTEGER, people TEXT, by TEXT, created INTEGER)`);
    q(`CREATE TABLE IF NOT EXISTS mark (sub TEXT, channel TEXT, last INTEGER, PRIMARY KEY (sub, channel))`);
    q(`CREATE TABLE IF NOT EXISTS react (msg INTEGER, uid TEXT, emoji TEXT, PRIMARY KEY (msg, uid, emoji))`);
    q(`CREATE TABLE IF NOT EXISTS item (id TEXT PRIMARY KEY, kind TEXT, title TEXT, data TEXT, channel TEXT, perm TEXT, uid TEXT, by TEXT, created INTEGER, updated INTEGER)`);
    q(`CREATE TABLE IF NOT EXISTS chunk (file TEXT, n INTEGER, data BLOB, PRIMARY KEY (file, n))`);
    q(`CREATE TABLE IF NOT EXISTS act (id INTEGER PRIMARY KEY AUTOINCREMENT, uid TEXT, by TEXT, what TEXT, title TEXT, kind TEXT, ref TEXT, channel TEXT, at INTEGER)`);
    q(`CREATE TABLE IF NOT EXISTS workout (id TEXT PRIMARY KEY, uid TEXT, at INTEGER, minutes INTEGER, name TEXT, data TEXT)`);
    // Columns added to tables that already hold messages and tasks.
    const add = (table: string, cols: [string, string][]) => {
      const have = new Set(this.sql.exec(`SELECT name FROM pragma_table_info('${table}')`).toArray().map((r) => r.name));
      for (const [c, type] of cols) if (!have.has(c)) q(`ALTER TABLE ${table} ADD COLUMN ${c} ${type}`);
    };
    add("msg", [["channel", "TEXT DEFAULT 'general'"], ["uid", "TEXT"], ["thread", "INTEGER"], ["mentions", "TEXT"], ["rev", "INTEGER DEFAULT 0"], ["edited", "INTEGER"], ["gone", "INTEGER"]]);
    add("ptask", [["who", "TEXT"], ["channel", "TEXT"]]);      // channel: only for tasks posted in a private one
    q(`CREATE INDEX IF NOT EXISTS msg_feed ON msg (channel, rev)`);
    q(`CREATE INDEX IF NOT EXISTS msg_thread ON msg (thread)`);
  }

  // ---- Small stores

  private meta(k: string): string | null { return (this.sql.exec(`SELECT v FROM meta WHERE k = ?`, k).toArray()[0]?.v as string) ?? null; }
  private setMeta(k: string, v: string) { this.sql.exec(`INSERT OR REPLACE INTO meta VALUES (?, ?)`, k, v); }
  private rev(): number { const n = Number(this.meta("rev") ?? 0) + 1; this.setMeta("rev", String(n)); return n; }
  private rows(q: string, ...a: SqlStorageValue[]): Row[] { return this.sql.exec(q, ...a).toArray(); }
  private get locked() { return this.meta("locked") === "1"; }
  private get dm() { return this.meta("kind") === "dm"; }
  private get name() { return this.meta("name") ?? "Team"; }
  private get settings() {
    return { invite: "admins", channels: "members", link: "ask", goal: 0, ...parse<Record<string, unknown>>(this.meta("settings"), {}) } as { invite: string; channels: string; link: string; goal: number };
  }

  /** First use: bring over the people, pages and lists the space had in plain storage. Its first person owns it. */
  private async seed(id: string): Promise<boolean> {
    this.id = id;
    if (this.meta("seeded")) return true;
    const old = await getJSON<{ name: string; pages?: { id: string; title: string }[]; lists?: { id: string; title: string; url: string }[]; crew?: string[]; kind?: string } | null>(this.env, `space:${id}`, null);
    if (!old) return false;
    const names = new Map<string, string>();
    for (const s of old.crew ?? []) names.set(s, (await getJSON<{ name?: string } | null>(this.env, `crew:${s}`, null))?.name ?? "Member");
    if (this.meta("seeded")) return true;                     // another request got here while we were reading
    const now = Date.now();
    this.setMeta("name", old.name);
    this.sql.exec(`INSERT OR IGNORE INTO channel VALUES ('general', 'general', 0, '[]', '', ?)`, now);
    this.sql.exec(`INSERT OR IGNORE INTO project VALUES (?, 'Tasks', '', '', ?, ?, 1)`, TASKS, now, now);
    (old.crew ?? []).forEach((s, i) => this.put(s, names.get(s)!, i ? "member" : "owner", "active"));
    for (const p of old.pages ?? []) this.sql.exec(`INSERT OR IGNORE INTO item VALUES (?, 'note', ?, '{}', NULL, 'edit', NULL, '', ?, ?)`, p.id, p.title, now, now);
    for (const l of old.lists ?? []) this.sql.exec(`INSERT OR IGNORE INTO item VALUES (?, 'list', ?, ?, NULL, 'edit', NULL, '', ?, ?)`, l.id, l.title, JSON.stringify({ url: l.url }), now, now);
    this.setMeta("seeded", "1");
    return true;
  }

  private put(sub: string, name: string, role: Role, status: string, channels: string[] = []) {
    this.sql.exec(`INSERT INTO member (sub, uid, name, role, status, channels, notify, share, health, joined, seen, v2) VALUES (?, ?, ?, ?, ?, ?, 'all', '{}', NULL, ?, 0, 0)
      ON CONFLICT (sub) DO UPDATE SET name = excluded.name, role = excluded.role, status = excluded.status, channels = excluded.channels, joined = excluded.joined`,
      sub, hex(6), name.slice(0, 40) || "Member", role, status, JSON.stringify(channels), Date.now());
    this.caughtUp(sub, this.rows(`SELECT id FROM channel`).map((c) => c.id as string));
  }
  /** What was said before you came isn't unread. */
  private caughtUp(sub: string, channels: string[]) {
    for (const c of channels) {
      const last = this.rows(`SELECT MAX(id) AS m FROM msg WHERE channel = ?`, c)[0].m ?? 0;
      this.sql.exec(`INSERT INTO mark VALUES (?, ?, ?) ON CONFLICT (sub, channel) DO UPDATE SET last = MAX(last, excluded.last)`, sub, c, last);
    }
  }
  private channelsOf(sub: string): string[] {
    const me = this.meFor(sub);
    return me?.sub ? this.rows(`SELECT id FROM channel`).map((c) => c.id as string).filter((c) => this.inChannel(me, c)) : [];
  }
  private member(sub: string): Row | undefined { return this.rows(`SELECT * FROM member WHERE sub = ?`, sub)[0]; }
  private active(): Row[] { return this.rows(`SELECT * FROM member WHERE status = 'active' ORDER BY joined`); }

  // ---- Called by the server itself (crew.ts, share.ts, doc.ts), never straight from the internet

  /** A new team or direct message, private from its first moment. */
  async create(id: string, name: string, people: { sub: string; name: string }[], kind: "team" | "dm", locked: boolean): Promise<void> {
    this.id = id;
    if (!this.meta("seeded")) {
      const now = Date.now();
      this.setMeta("name", name); this.setMeta("kind", kind); this.setMeta("locked", locked ? "1" : "0");
      this.sql.exec(`INSERT OR IGNORE INTO channel VALUES ('general', 'general', 0, '[]', '', ?)`, now);
      this.sql.exec(`INSERT OR IGNORE INTO project VALUES (?, 'Tasks', '', '', ?, ?, 1)`, TASKS, now, now);
      people.forEach((p, i) => this.put(p.sub, p.name, i && kind === "team" ? "member" : "owner", "active"));
      this.setMeta("seeded", "1");
    }
  }

  /** Opening a direct message. If you had left it you're back, with what was written meanwhile unread; the other person isn't pulled back in. */
  async openDM(id: string, me: { sub: string; name: string }, other: { sub: string; name: string }): Promise<{ created: boolean }> {
    if (!this.meta("seeded")) { await this.create(id, "Direct message", [me, other], "dm", true); return { created: true }; }
    this.id = id;
    if (!this.member(me.sub)) this.put(me.sub, me.name, "owner", "active");
    else this.sql.exec(`UPDATE member SET status = 'active', name = ? WHERE sub = ? AND status = 'left'`, me.name.slice(0, 40) || "Member", me.sub);
    return { created: false };
  }

  /** You followed the team's link. Someone who was removed can only come back by invitation. */
  async joinByLink(id: string, sub: string, name: string): Promise<{ status: "active" | "pending" | "no"; name: string }> {
    if (!(await this.seed(id))) return { status: "no", name: "" };
    const m = this.member(sub);
    if (m?.status === "active" || m?.status === "pending") {
      this.sql.exec(`UPDATE member SET name = ? WHERE sub = ?`, name.slice(0, 40) || (m.name as string), sub);
      return { status: m.status, name: this.name };
    }
    if (this.dm || m?.status === "removed") return { status: "no", name: "" };
    const open = !this.locked || this.settings.link === "open";
    if (!open && this.settings.link !== "ask") return { status: "no", name: "" };
    this.put(sub, name, this.active().length ? "member" : "owner", open ? "active" : "pending");
    if (open) this.log(this.meFor(sub)!, "joined", "", "person", "");
    else this.ctx.waitUntil(this.tellAdmins(`${name} asked to join ${this.name}.`));
    return { status: open ? "active" : "pending", name: this.name };
  }

  async mayInvite(id: string, sub: string, role: Role): Promise<{ ok: boolean; boss: boolean; name: string }> {
    if (!(await this.seed(id)) || this.dm) return { ok: false, boss: false, name: "" };
    const me = this.meFor(sub);
    const boss = me?.role === "owner" || me?.role === "admin";
    const ok = !!me && (boss || (me.role === "member" && this.settings.invite === "members" && role === "member"));
    return { ok, boss, name: this.name };
  }
  async has(id: string, sub: string): Promise<boolean> { return (await this.seed(id)) && this.member(sub)?.status === "active"; }

  /** Accepting an invitation. */
  async admit(id: string, sub: string, name: string, role: Role, channels: string[]): Promise<{ name: string; others: string[] } | null> {
    if (!(await this.seed(id))) return null;
    if (this.member(sub)?.status !== "active") {
      const known = this.rows(`SELECT id FROM channel`).map((c) => c.id as string);
      this.put(sub, name, role, "active", channels.filter((c) => known.includes(c)));
      this.log(this.meFor(sub)!, "joined", "", "person", "");
    }
    return { name: this.name, others: this.active().map((m) => m.sub as string).filter((s) => s !== sub) };
  }

  /** You left, or deleted your account (then your name goes from what you wrote as well). */
  async leave(id: string, sub: string, forget = false, final = false): Promise<void> {
    if (!(await this.seed(id))) return;
    const m = this.member(sub);
    if (!m) return;
    this.sql.exec(`UPDATE member SET status = 'left', health = NULL WHERE sub = ?`, sub);
    if (forget) {
      const uid = m.uid as string;
      for (const t of ["msg", "item", "act"]) this.sql.exec(`UPDATE ${t} SET by = 'Former member' WHERE uid = ?`, uid);
      this.sql.exec(`UPDATE ptask SET assignee = '', who = NULL WHERE who = ?`, uid);
      this.sql.exec(`DELETE FROM workout WHERE uid = ?`, uid);
      this.sql.exec(`DELETE FROM member WHERE sub = ?`, sub);
    }
    const rest = this.active();
    if (!rest.length && final) { await this.erase(); return; }
    // A team always has an owner: the longest-standing admin, or else member.
    if (rest.length && !this.dm && !rest.some((r) => r.role === "owner")) {
      const next = rest.find((r) => r.role === "admin") ?? rest.find((r) => r.role === "member") ?? rest[0];
      this.sql.exec(`UPDATE member SET role = 'owner', channels = '[]' WHERE sub = ?`, next.sub);
    }
  }

  private async erase(): Promise<void> {
    for (const p of this.rows(`SELECT id FROM item WHERE kind IN ('note', 'meeting')`)) {
      await this.env.DOCS.get(this.env.DOCS.idFromName(p.id as string)).erase(p.id as string);
    }
    await this.env.KEEL.delete(`space:${this.id}`);
    await this.ctx.storage.deleteAll();
    this.tables();
  }

  /** What you may do with a page of this team. */
  async page(id: string, sub: string | null, page: string): Promise<{ can: "no" | "view" | "edit"; name: string }> {
    if (!(await this.seed(id))) return { can: "no", name: "" };
    const me = this.meFor(sub);
    const it = this.rows(`SELECT * FROM item WHERE id = ?`, page)[0];
    if (!me || !it || !this.sees(me, it)) return { can: "no", name: "" };
    return { can: this.edits(me, it) ? "edit" : "view", name: me.name };
  }
  async pageEdited(id: string, sub: string | null, page: string, title: string): Promise<void> {
    if (!(await this.seed(id))) return;
    const now = Date.now();
    this.sql.exec(`UPDATE item SET title = ?, updated = ? WHERE id = ?`, title, now, page);
    const me = this.meFor(sub);
    // One line per person and page every half hour, not one per keystroke.
    if (me && !this.rows(`SELECT 1 FROM act WHERE ref = ? AND uid = ? AND what = 'edited' AND at > ?`, page, me.uid, now - 1_800_000).length) {
      this.log(me, "edited", title, "note", page, this.rows(`SELECT channel FROM item WHERE id = ?`, page)[0]?.channel as string | null);
    }
  }
  /** The Apple account behind a team member, for starting a direct message. */
  async resolve(id: string, sub: string, uid: string): Promise<{ sub: string; name: string } | null> {
    if (!(await this.has(id, sub))) return null;
    const m = this.rows(`SELECT sub, name FROM member WHERE uid = ? AND status = 'active'`, uid)[0];
    return m ? { sub: m.sub as string, name: m.name as string } : null;
  }
  async people(id: string, sub: string): Promise<{ sub: string; name: string }[]> {
    if (!(await this.has(id, sub))) return [];
    return this.active().map((m) => ({ sub: m.sub as string, name: m.name as string }));
  }
  /** Everything Today, Tasks, Calendar and Teams need, in one go. */
  async home(id: string, sub: string): Promise<string | null> {
    if (!(await this.seed(id))) return null;
    const m = this.member(sub);
    if (m?.status === "pending") return JSON.stringify({ id, name: this.name, kind: "team", pending: true });
    const me = this.meFor(sub);
    if (!me) return null;
    this.arrived(me);
    return JSON.stringify(this.overview(me));
  }

  // ---- Who may do what

  private meFor(sub: string | null): Me | null {
    if (!sub) return this.locked ? null : { sub: null, uid: "", name: "", role: "link", channels: ["general"] };
    const m = this.member(sub);
    if (m?.status === "active") {
      const role = m.role as Role;
      return { sub, uid: m.uid as string, name: m.name as string, role, channels: role === "guest" ? parse<string[]>(m.channels, []) : null };
    }
    return this.locked || m?.status === "removed" ? null : { sub: null, uid: "", name: "", role: "link", channels: ["general"] };
  }
  private boss(me: Me) { return !this.dm && (me.role === "owner" || me.role === "admin"); }
  private inChannel(me: Me, id: string | null | undefined): boolean {
    if (!id) return me.role !== "guest";
    const c = this.rows(`SELECT private, people FROM channel WHERE id = ?`, id)[0];
    if (!c) return false;
    if (me.channels && !me.channels.includes(id)) return false;
    return !c.private || parse<string[]>(c.people, []).includes(me.uid);
  }
  private sees(me: Me, item: Row): boolean { return item.uid === me.uid && !!me.uid ? true : this.inChannel(me, item.channel as string | null); }
  private edits(me: Me, item: Row): boolean { return item.perm !== "view" || this.boss(me) || (!!me.uid && item.uid === me.uid); }
  /** Tasks from a private channel stay in it. Guests see only their own, and those posted in a channel of theirs. */
  private seesTask(me: Me, t: Row): boolean {
    if (t.who && t.who === me.uid) return true;
    if (t.channel) return this.inChannel(me, t.channel as string);
    if (me.role !== "guest") return true;
    const id = t.id as string;
    return this.rows(`SELECT channel, item FROM msg WHERE item LIKE ? AND gone IS NULL`, `%"ref":"${id.replace(/[^A-Za-z0-9-]/g, "")}"%`)
      .some((m) => this.inChannel(me, m.channel as string));
  }

  /** You opened this in a Keel that knows teams. Once everyone has, the link alone stops working. */
  private arrived(me: Me) {
    if (!me.sub) return;
    const now = Date.now(), m = this.member(me.sub)!;
    if (now - Number(m.seen) > 45_000) this.sql.exec(`UPDATE member SET seen = ? WHERE sub = ?`, now, me.sub);
    if (!m.v2) this.sql.exec(`UPDATE member SET v2 = ? WHERE sub = ?`, now, me.sub);
    if (!this.locked && Number(this.meta("linkUsed") ?? 0) < now - 14 * 86_400_000 && this.active().every((x) => !!x.v2)) this.lock();
  }
  private lock() {
    this.setMeta("locked", "1");
    this.sql.exec(`DELETE FROM watcher`);                     // alerts now go to members' own devices
    const pages = this.rows(`SELECT id FROM item WHERE kind = 'note'`).map((r) => r.id as string);
    this.ctx.waitUntil(Promise.all(pages.map((p) => this.env.DOCS.get(this.env.DOCS.idFromName(p)).belongTo(p, this.id))));
  }
  private log(me: Me, what: string, title: string, kind: string, ref: string, channel: string | null = null) {
    this.sql.exec(`INSERT INTO act (uid, by, what, title, kind, ref, channel, at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`, me.uid, me.name, what, title.slice(0, 200), kind, ref, channel, Date.now());
    this.sql.exec(`DELETE FROM act WHERE id <= (SELECT MAX(id) FROM act) - 500`);
  }

  // ---- The team as one person sees it

  private overview(me: Me) {
    const s = this.settings, now = Date.now();
    const mine = this.member(me.sub!)!;
    const people = this.rows(`SELECT * FROM member WHERE status = 'active' OR (status = 'pending' AND ?) ORDER BY joined`, this.boss(me) ? 1 : 0).map((m) => ({
      id: m.uid, name: m.name, role: m.role, pending: m.status === "pending", seen: m.seen, channels: parse<string[]>(m.channels, []),
    }));
    const channels = this.rows(`SELECT * FROM channel ORDER BY created`).filter((c) => this.inChannel(me, c.id as string)).map((c) => {
      const mark = Number(this.rows(`SELECT last FROM mark WHERE sub = ? AND channel = ?`, me.sub, c.id)[0]?.last ?? 0);
      const n = this.rows(`SELECT COUNT(*) AS n, SUM(CASE WHEN mentions LIKE ? OR mentions LIKE '%"all"%' THEN 1 ELSE 0 END) AS at FROM msg WHERE channel = ? AND id > ? AND gone IS NULL AND COALESCE(uid, '') != ?`, `%"${me.uid}"%`, c.id, mark, me.uid)[0];
      const last = this.rows(`SELECT * FROM msg WHERE channel = ? AND gone IS NULL ORDER BY id DESC LIMIT 1`, c.id)[0];
      return { id: c.id, name: c.name, private: !!c.private, people: parse<string[]>(c.people, []), unread: Number(n.n ?? 0), mentions: Number(n.at ?? 0),
        last: last ? { by: last.by, uid: last.uid ?? "", text: (last.text as string) || (parse<Item | null>(last.item, null)?.title ?? ""), at: last.at } : null };
    });
    const tasks = this.rows(`SELECT t.*, p.name AS pname FROM ptask t JOIN project p ON p.id = t.project WHERE t.status != 'done' OR t.updated > ? ORDER BY t.updated DESC LIMIT 400`, now - 86_400_000)
      .filter((t) => this.seesTask(me, t)).map((t) => ({ ...this.task(t), project: t.project, projectName: t.project === TASKS ? "" : t.pname }));
    const events = this.rows(`SELECT * FROM item WHERE kind = 'event' ORDER BY updated DESC LIMIT 300`).filter((i) => this.sees(me, i)).map((i) => this.item(me, i));
    const changes = this.rows(`SELECT * FROM act WHERE at > ? AND uid != ? ORDER BY id DESC LIMIT 60`, now - 2 * 86_400_000, me.uid)
      .filter((a) => me.role !== "guest" ? !a.channel || this.inChannel(me, a.channel as string) : !!a.channel && this.inChannel(me, a.channel as string))
      .map((a) => ({ id: a.id, by: a.by, what: a.what, title: a.title, kind: a.kind, ref: a.ref, at: a.at }));
    return {
      id: this.id, kind: this.dm ? "dm" : "team", name: this.dm ? (people.find((p) => p.id !== me.uid)?.name ?? "Direct message") : this.name,
      me: { id: me.uid, role: me.role, notify: mine.notify, share: { count: false, workouts: false, health: false, ...parse<object>(mine.share, {}) } },
      settings: s, people, channels, tasks, events, changes, locked: this.locked,
      waiting: this.locked ? [] : this.active().filter((m) => !m.v2).map((m) => m.name),
    };
  }

  private task(t: Row) {
    return { id: t.id, title: t.title, status: t.status, assignee: t.assignee ?? "", who: t.who ?? "", due: t.due ?? "", notes: t.notes ?? "", pos: t.pos, updated: t.updated, by: t.by ?? "" };
  }
  private item(me: Me, i: Row) {
    return { id: i.id, kind: i.kind, title: i.title, data: parse<unknown>(i.data, {}), channel: i.channel ?? null, perm: i.perm, by: i.by, uid: i.uid ?? "", updated: i.updated, canEdit: this.edits(me, i) };
  }

  // ---- Requests

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url);
    const id = url.pathname.split("/")[2] ?? "";
    if (!(await this.seed(id))) return no("not found", 404);
    const v2 = url.searchParams.get("v") === "2";
    const me = this.meFor(req.headers.get("x-keel-me"));
    if (!me) return no("You're not in this team.");
    if (v2 && me.role === "link") return no("Join this team first.");
    if (v2) this.arrived(me);
    else if (me.role === "link") this.setMeta("linkUsed", String(Date.now()));
    const path = url.pathname.split("/").slice(3);
    const isFile = path[0] === "file" && req.method === "POST";
    const b = req.method === "POST" && !isFile ? ((await req.json().catch(() => ({}))) as Record<string, unknown>) : {};
    // Older versions of Keel say who they are themselves; that only counts where there's no sign-in to go by.
    if (me.role === "link") me.name = str(b.by, 40).trim() || str(url.searchParams.get("by"), 40) || "Someone";
    const post = req.method === "POST";

    switch (path[0]) {
      case undefined: return req.method === "GET" ? json(v2 ? this.overview(me) : this.old(me)) : no("not found", 404);
      case "settings": return post ? this.change(me, b) : no("not found", 404);
      case "me": return post ? this.mine(me, b) : no("not found", 404);
      case "people": return post ? this.person(me, path[1] ?? "", b, url) : no("not found", 404);
      case "channels": return post ? this.channel(me, path[1], b) : no("not found", 404);
      case "read": {
        if (post && me.sub && this.inChannel(me, str(b.channel, 40))) {
          this.sql.exec(`INSERT INTO mark VALUES (?, ?, ?) ON CONFLICT (sub, channel) DO UPDATE SET last = MAX(last, excluded.last)`, me.sub, str(b.channel, 40), Number(b.last) || 0);
        }
        return json({ ok: true });
      }
      case "chat": return this.chat(me, req.method, path[1], b, url, v2);
      case "projects": return this.projects(me, req.method, path[1], path[2], b, url);
      case "items": return this.items(me, req.method, path[1], b);
      case "file": return this.file(me, req, path[1], url);
      case "train": return this.train(me, req.method, b, url);
      case "page": return post ? this.addPage(me, b) : no("not found", 404);
      case "list": {
        if (!post || me.role === "guest") return no("not found", 404);
        if (!/^[a-f0-9]{32}$/.test(str(b.id, 32))) return no("bad list", 400);
        const channel = this.where(me, b);
        if (channel === undefined) return no("Pick a channel you're in.");
        this.save(me, str(b.id, 32), "list", str(b.title, 120) || "List", { url: str(b.url, 300) }, channel, "edit");
        return json({ ok: true });
      }
      case "changes": {
        const out = [];
        for (const p of this.rows(`SELECT * FROM item WHERE kind = 'note' ORDER BY updated DESC LIMIT 60`).filter((i) => this.sees(me, i))) {
          const sp = await getJSON<{ title: string; version: number; updated: number; lastBy?: string } | null>(this.env, `spage:${p.id}`, null);
          if (sp) out.push({ id: p.id, title: sp.title, version: sp.version, updated: sp.updated, lastBy: sp.lastBy ?? "" });
        }
        return json(out);
      }
    }
    return no("not found", 404);
  }

  /** The shape older versions of Keel read. */
  private old(me: Me) {
    const items = this.rows(`SELECT * FROM item WHERE kind IN ('note', 'list') ORDER BY created`).filter((i) => this.sees(me, i));
    return {
      name: this.name, members: this.active().map((m) => m.name),
      pages: items.filter((i) => i.kind === "note").map((i) => ({ id: i.id, title: i.title })),
      lists: items.filter((i) => i.kind === "list").map((i) => ({ id: i.id, title: i.title, url: parse<{ url?: string }>(i.data, {}).url ?? "" })),
    };
  }

  private async change(me: Me, b: Record<string, unknown>): Promise<Response> {
    if (this.dm) return no("not found", 404);
    const s = this.settings;
    // Anyone but a guest may set the workout goal; the rest is for admins.
    if (typeof b.goal === "number" && me.role !== "guest" && me.role !== "link") s.goal = Math.min(500, Math.max(0, Math.round(b.goal)));
    if (this.boss(me)) {
      const pick = (v: unknown, of: string[], now: string) => (of.includes(String(v)) ? String(v) : now);
      s.invite = pick(b.invite, ["admins", "members"], s.invite);
      s.channels = pick(b.channels, ["admins", "members"], s.channels);
      s.link = pick(b.link, ["off", "ask", "open"], s.link);
      const name = str(b.name, 80).trim();
      if (name && name !== this.name) {
        this.setMeta("name", name);
        const old = await getJSON<Record<string, unknown>>(this.env, `space:${this.id}`, {});
        await this.env.KEEL.put(`space:${this.id}`, JSON.stringify({ ...old, name }));
      }
      if (b.lock === true && !this.locked) this.lock();
    } else if (["invite", "channels", "link", "name", "lock"].some((k) => k in b)) return no("Only admins can change that.");
    this.setMeta("settings", JSON.stringify(s));
    return json(me.sub ? this.overview(me) : { ok: true });
  }

  private mine(me: Me, b: Record<string, unknown>): Response {
    if (!me.sub) return no("Sign in first.");
    if (["all", "mentions", "none"].includes(String(b.notify))) this.sql.exec(`UPDATE member SET notify = ? WHERE sub = ?`, String(b.notify), me.sub);
    if (b.share && typeof b.share === "object") {
      const r = b.share as Record<string, unknown>;
      const share = { count: r.count === true, workouts: r.workouts === true, health: r.health === true };
      this.sql.exec(`UPDATE member SET share = ? WHERE sub = ?`, JSON.stringify(share), me.sub);
      // Turning something off takes back what was already shared.
      if (!share.health) this.sql.exec(`UPDATE member SET health = NULL WHERE sub = ?`, me.sub);
      if (!share.workouts) this.sql.exec(`UPDATE workout SET data = NULL, name = '' WHERE uid = ?`, me.uid);
      if (!share.count && !share.workouts) this.sql.exec(`DELETE FROM workout WHERE uid = ?`, me.uid);
    }
    if (b.health && typeof b.health === "object" && parse<{ health?: boolean }>(this.member(me.sub)!.share, {}).health) {
      const h = b.health as Record<string, unknown>, out: Record<string, number> = { at: Date.now() };
      for (const k of ["sleep", "tide", "heart"]) if (typeof h[k] === "number" && Number.isFinite(h[k])) out[k] = Math.round(h[k] as number);
      this.sql.exec(`UPDATE member SET health = ? WHERE sub = ?`, JSON.stringify(out), me.sub);
    }
    return json(this.overview(me));
  }

  private async person(me: Me, uid: string, b: Record<string, unknown>, url: URL): Promise<Response> {
    const m = this.rows(`SELECT * FROM member WHERE uid = ?`, uid)[0];
    if (!m || this.dm) return no("not found", 404);
    if (!this.boss(me)) return no("Only admins can change that.");
    if (m.role === "owner" && me.role !== "owner") return no("Only an owner can change an owner.");
    const owners = this.active().filter((x) => x.role === "owner").length;
    const sub = m.sub as string;
    if (b.approve === true && m.status === "pending") {
      this.put(sub, m.name as string, "member", "active");
      await addSpace(this.env, sub, { id: this.id, name: this.name, url: `${url.origin}/space/${this.id}` });
      this.ctx.waitUntil(pushPerson(this.env, sub, { aps: { alert: { title: this.name, body: `You're in ${this.name} now.` }, sound: "default" }, keel: "chat", space: this.id }).then(() => undefined));
    } else if (b.remove === true) {
      if (m.role === "owner" && owners < 2) return no("Make someone else the owner first.", 409);
      this.sql.exec(`UPDATE member SET status = 'removed', health = NULL WHERE uid = ?`, uid);
      if (!this.locked) this.lock();                          // or they could walk back in with the link
      await dropSpace(this.env, sub, this.id);
    } else if (["owner", "admin", "member", "guest"].includes(String(b.role))) {
      const role = String(b.role) as Role;
      if (role === "owner" && me.role !== "owner") return no("Only an owner can make someone an owner.");
      if (m.role === "owner" && role !== "owner" && owners < 2) return no("Make someone else the owner first.", 409);
      const before = this.channelsOf(sub);
      this.sql.exec(`UPDATE member SET role = ?, channels = ? WHERE uid = ?`, role, JSON.stringify(role === "guest" ? list(b.channels) : []), uid);
      this.caughtUp(sub, this.channelsOf(sub).filter((c) => !before.includes(c)));
    }
    return json(this.overview(this.meFor(me.sub)!));
  }

  private async channel(me: Me, cid: string | undefined, b: Record<string, unknown>): Promise<Response> {
    if (!me.sub || this.dm || me.role === "guest") return no("You can't change channels here.");
    if (!this.boss(me) && this.settings.channels !== "members") return no("Only admins can change channels here.");
    const name = str(b.name, 40).trim().replace(/^#+/, "").trim();
    const everyone = new Set(this.active().map((m) => m.uid as string));
    const people = list(b.people).filter((p) => everyone.has(p));
    if (!cid) {
      if (!name) return no("Name the channel.", 400);
      if (this.rows(`SELECT id FROM channel`).length >= 100) return no("That's the most channels a team can have.", 400);
      this.sql.exec(`INSERT INTO channel VALUES (?, ?, ?, ?, ?, ?)`, hex(6), name, b.private === true ? 1 : 0, JSON.stringify([...new Set([me.uid, ...people])]), me.uid, Date.now());
    } else {
      const c = this.rows(`SELECT * FROM channel WHERE id = ?`, cid)[0];
      if (!c || !this.inChannel(me, cid)) return no("not found", 404);
      if (b.delete === true) {
        if (cid === "general") return no("Every team keeps one channel.", 400);
        if (!this.boss(me) && c.by !== me.uid) return no("Only admins can delete this channel.");
        // Its pages first: if one can't be erased the channel is still here to try again. Repeats for any added meanwhile.
        for (let pages; (pages = this.rows(`SELECT id FROM item WHERE channel = ? AND kind IN ('note', 'meeting')`, cid).map((p) => p.id as string)).length;) {
          await Promise.all(pages.map((p) => this.env.DOCS.get(this.env.DOCS.idFromName(p)).erase(p)));
          for (const p of pages) this.sql.exec(`DELETE FROM item WHERE id = ?`, p);
        }
        this.sql.exec(`DELETE FROM react WHERE msg IN (SELECT id FROM msg WHERE channel = ?)`, cid);
        this.sql.exec(`DELETE FROM msg WHERE channel = ?`, cid);
        this.sql.exec(`DELETE FROM chunk WHERE file IN (SELECT id FROM item WHERE channel = ?)`, cid);
        this.sql.exec(`DELETE FROM item WHERE channel = ?`, cid);
        this.sql.exec(`DELETE FROM ptask WHERE channel = ?`, cid);
        this.sql.exec(`DELETE FROM mark WHERE channel = ?`, cid);
        this.sql.exec(`DELETE FROM channel WHERE id = ?`, cid);
      } else {
        if (name) this.sql.exec(`UPDATE channel SET name = ? WHERE id = ?`, name, cid);
        if (c.private && Array.isArray(b.people)) {
          const before = parse<string[]>(c.people, []);
          this.sql.exec(`UPDATE channel SET people = ? WHERE id = ?`, JSON.stringify([...new Set([me.uid, ...people])]), cid);
          for (const m of this.active()) if (people.includes(m.uid as string) && !before.includes(m.uid as string)) this.caughtUp(m.sub as string, [cid]);
        }
      }
    }
    return json(this.overview(me));
  }

  // ---- Messages

  private message(r: Row, me: Me, v2: boolean) {
    const m: Record<string, unknown> = { id: r.id, by: r.by, text: r.gone ? "" : r.text, at: r.at };
    let item = r.gone ? null : parse<Item | null>(r.item, null);
    if (item && !v2 && !OLD_KINDS.includes(item.kind)) item = { kind: "note", title: item.title, body: item.body };
    if (item?.kind === "task" && item.ref) {
      // A shared task shows as it is now, not as it was when it was posted.
      const t = this.rows(`SELECT * FROM ptask WHERE id = ?`, item.ref)[0];
      if (t) item = { ...item, title: t.title as string, due: (t.due as string) || undefined, who: (t.assignee as string) || undefined, data: { status: t.status } };
    }
    if (item) m.item = item;
    if (!v2) return m;
    const reactions = new Map<string, { n: number; mine: boolean }>();
    for (const x of this.rows(`SELECT uid, emoji FROM react WHERE msg = ?`, r.id)) {
      const e = reactions.get(x.emoji as string) ?? { n: 0, mine: false };
      e.n++; e.mine ||= x.uid === me.uid; reactions.set(x.emoji as string, e);
    }
    const replies = this.rows(`SELECT COUNT(*) AS n FROM msg WHERE thread = ? AND gone IS NULL`, r.id)[0].n;
    return { ...m, uid: r.uid ?? "", rev: r.rev, thread: r.thread ?? 0, edited: !!r.edited, gone: !!r.gone, replies, mentions: parse<string[]>(r.mentions, []),
      reactions: [...reactions].map(([emoji, e]) => ({ emoji, ...e })) };
  }

  private chat(me: Me, method: string, sub: string | undefined, b: Record<string, unknown>, url: URL, v2: boolean): Response {
    if (sub === "watch" && method === "POST") {
      const token = str(b.token, 200);
      if (!/^[a-f0-9]{32,200}$/i.test(token)) return no("bad token", 400);
      // Signed-in people get alerts on their own devices (see people.ts); this is only for older versions of Keel.
      if (!this.locked) this.sql.exec(`INSERT OR REPLACE INTO watcher VALUES (?, ?, ?, ?)`, token, b.sandbox ? 1 : 0, me.name, Date.now());
      return json({ ok: true, alerts: apnsReady(this.env) });
    }
    if (sub) return this.touch(me, Number(sub), b, v2);
    const channel = str(v2 ? (method === "GET" ? url.searchParams.get("channel") : b.channel) : "", 40) || "general";
    if (!this.inChannel(me, channel)) return no("You're not in this channel.");

    if (method === "GET") {
      if (!v2) {
        const after = Math.max(0, Number(url.searchParams.get("after") ?? 0) || 0);
        const rows = after > 0
          ? this.rows(`SELECT * FROM msg WHERE channel = 'general' AND gone IS NULL AND thread IS NULL AND id > ? ORDER BY id LIMIT 200`, after)
          : this.rows(`SELECT * FROM (SELECT * FROM msg WHERE channel = 'general' AND gone IS NULL AND thread IS NULL ORDER BY id DESC LIMIT 100) ORDER BY id`);
        const last = Number(this.rows(`SELECT MAX(id) AS m FROM msg WHERE channel = 'general' AND gone IS NULL AND thread IS NULL`)[0].m ?? 0);
        return json({ messages: rows.map((r) => this.message(r, me, false)), last });
      }
      const rev = Number(this.meta("rev") ?? 0);
      const thread = Number(url.searchParams.get("thread") ?? 0) || 0;
      const before = Number(url.searchParams.get("before") ?? 0) || 0;
      const since = url.searchParams.get("since");
      const rows = thread ? this.rows(`SELECT * FROM msg WHERE channel = ? AND (id = ? OR thread = ?) ORDER BY id LIMIT 500`, channel, thread, thread)
        : before ? this.rows(`SELECT * FROM (SELECT * FROM msg WHERE channel = ? AND thread IS NULL AND id < ? ORDER BY id DESC LIMIT 60) ORDER BY id`, channel, before)
        : since !== null ? this.rows(`SELECT * FROM msg WHERE channel = ? AND thread IS NULL AND rev > ? ORDER BY id LIMIT 300`, channel, Number(since) || 0)
        : this.rows(`SELECT * FROM (SELECT * FROM msg WHERE channel = ? AND thread IS NULL ORDER BY id DESC LIMIT 60) ORDER BY id`, channel);
      const last = Number(this.rows(`SELECT MAX(id) AS m FROM msg WHERE channel = ?`, channel)[0].m ?? 0);
      return json({ messages: rows.map((r) => this.message(r, me, true)), last, rev });
    }

    if (method !== "POST") return no("not found", 404);
    const text = str(b.text, 4000);
    const item = cleanItem(b.item);
    if (!text.trim() && !item) return no("empty message", 400);
    const parent = v2 ? Number(b.thread) || 0 : 0;
    if (parent && !this.rows(`SELECT 1 FROM msg WHERE id = ? AND channel = ? AND thread IS NULL`, parent, channel).length) return no("That message is gone.", 404);
    const mentions = list(b.mentions).filter((x) => x === "all" || /^[a-f0-9]{12}$/.test(x));
    const at = Date.now();
    // A task posted in a team is one task for everyone: ticking it here ticks it there.
    if (v2 && item?.kind === "task" && !item.ref && me.role !== "guest") {
      const tid = crypto.randomUUID();
      const who = this.active().find((m) => m.uid === item.who);
      this.addTask(me, TASKS, { id: tid, title: item.title, notes: item.body, due: item.due, who: who?.uid },
        this.rows(`SELECT 1 FROM channel WHERE id = ? AND private = 1`, channel).length ? channel : null);
      item.ref = tid; item.project = TASKS;
    }
    // A card may only point at something its sender can see.
    if (item?.ref && item.kind !== "task") {
      const it = this.rows(`SELECT * FROM item WHERE id = ?`, item.ref)[0];
      if (it && !this.sees(me, it)) delete item.ref;
      else if (it && it.uid === me.uid && it.channel && it.channel !== channel) this.sql.exec(`UPDATE item SET channel = NULL WHERE id = ?`, it.id);
    }
    const id = this.sql.exec(`INSERT INTO msg (by, text, item, at, channel, uid, thread, mentions, rev) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING id`,
      me.name, text, item ? JSON.stringify(item) : null, at, channel, me.uid || null, parent || null, JSON.stringify(mentions), this.rev()).one().id as number;
    if (parent) this.sql.exec(`UPDATE msg SET rev = ? WHERE id = ?`, this.rev(), parent);
    if (me.sub) this.sql.exec(`INSERT INTO mark VALUES (?, ?, ?) ON CONFLICT (sub, channel) DO UPDATE SET last = MAX(last, excluded.last)`, me.sub, channel, id);
    this.sql.exec(`DELETE FROM msg WHERE id <= ?`, id - 20_000);       // keep the newest 20,000 messages
    this.ctx.waitUntil(this.alert(me, { id, text, item, channel, parent, mentions }, str(b.token, 200)));
    return json(this.message(this.rows(`SELECT * FROM msg WHERE id = ?`, id)[0], me, v2));
  }

  /** React to a message, or edit or delete your own. */
  private touch(me: Me, id: number, b: Record<string, unknown>, v2: boolean): Response {
    const m = this.rows(`SELECT * FROM msg WHERE id = ?`, id)[0];
    if (!v2 || !m || m.gone || !this.inChannel(me, m.channel as string)) return no("not found", 404);
    const own = m.uid === me.uid;
    const emoji = str(b.react, 16);
    if (emoji) {
      const had = this.rows(`SELECT 1 FROM react WHERE msg = ? AND uid = ? AND emoji = ?`, id, me.uid, emoji).length;
      if (had) this.sql.exec(`DELETE FROM react WHERE msg = ? AND uid = ? AND emoji = ?`, id, me.uid, emoji);
      else if (this.rows(`SELECT DISTINCT emoji FROM react WHERE msg = ?`, id).length < 20) this.sql.exec(`INSERT INTO react VALUES (?, ?, ?)`, id, me.uid, emoji);
    } else if (b.delete === true) {
      if (!own && !this.boss(me)) return no("You can only delete your own messages.");
      this.sql.exec(`UPDATE msg SET gone = 1, text = '', item = NULL WHERE id = ?`, id);
      this.sql.exec(`DELETE FROM react WHERE msg = ?`, id);
      if (m.thread) this.sql.exec(`UPDATE msg SET rev = ? WHERE id = ?`, this.rev(), m.thread);
    } else if (str(b.text, 4000).trim()) {
      if (!own) return no("You can only edit your own messages.");
      this.sql.exec(`UPDATE msg SET text = ?, edited = 1 WHERE id = ?`, str(b.text, 4000), id);
    }
    this.sql.exec(`UPDATE msg SET rev = ? WHERE id = ?`, this.rev(), id);
    return json(this.message(this.rows(`SELECT * FROM msg WHERE id = ?`, id)[0], me, true));
  }

  /** Alerts the people who can see this message, each the way they chose. */
  private async alert(from: Me, m: { id: number; text: string; item?: Item; channel: string; parent: number; mentions: string[] }, senderToken: string): Promise<void> {
    if (!apnsReady(this.env)) return;
    const what = m.item ? `shared ${m.item.kind === "event" ? "an" : "a"} ${m.item.kind}: ${m.item.title}` : m.text;
    const cname = this.rows(`SELECT name FROM channel WHERE id = ?`, m.channel)[0]?.name ?? "general";
    const many = this.rows(`SELECT COUNT(*) AS n FROM channel`)[0].n as number;
    const title = this.dm ? from.name : many > 1 ? `${this.name} #${cname}` : this.name;
    const payload = {
      aps: { alert: { title: title.slice(0, 60), body: (this.dm ? what : `${from.name}: ${what}`).slice(0, 180) }, sound: "default", "thread-id": `space-${this.id}-${m.channel}` },
      keel: "chat", space: this.id, channel: m.channel,
    };
    const inThread = new Set(m.parent ? this.rows(`SELECT uid FROM msg WHERE id = ? OR thread = ?`, m.parent, m.parent).map((r) => r.uid) : []);
    const told = new Set<string>([senderToken]);
    for (const p of this.active()) {
      if (p.sub === from.sub) continue;
      const you = this.meFor(p.sub as string)!;
      if (!this.inChannel(you, m.channel)) continue;
      const yours = this.dm || m.mentions.includes(you.uid) || m.mentions.includes("all") || inThread.has(you.uid);
      if (p.notify === "none" || (p.notify === "mentions" && !yours)) continue;
      for (const t of await pushPerson(this.env, p.sub as string, payload, senderToken)) told.add(t);
    }
    if (this.locked || m.channel !== "general") return;
    const watchers = this.rows(`SELECT token, sandbox FROM watcher`).filter((w) => !told.has(w.token as string)).map((w) => ({ token: w.token as string, sandbox: !!w.sandbox }));
    for (const t of await pushAll(this.env, watchers, payload)) this.sql.exec(`DELETE FROM watcher WHERE token = ?`, t);
  }
  private async tellAdmins(body: string): Promise<void> {
    for (const p of this.active().filter((m) => m.role === "owner" || m.role === "admin")) {
      await pushPerson(this.env, p.sub as string, { aps: { alert: { title: this.name, body }, sound: "default" }, keel: "team", space: this.id });
    }
  }

  // ---- Projects and tasks

  private present(pid: string, by?: string): string[] {
    let m = this.here.get(pid);
    if (!m) { m = new Map(); this.here.set(pid, m); }
    if (by) m.set(by, Date.now());
    const now = Date.now();
    for (const [n, t] of m) if (now - t > 15_000) m.delete(n);
    return [...m.keys()];
  }
  private projectState(pid: string, me: Me) {
    const p = this.rows(`SELECT * FROM project WHERE id = ?`, pid)[0];
    if (!p) return null;
    const tasks = this.rows(`SELECT * FROM ptask WHERE project = ? ORDER BY pos, updated`, pid).filter((t) => this.seesTask(me, t)).map((t) => this.task(t));
    return { id: p.id, name: p.name, notes: p.notes ?? "", by: p.by, created: p.created, updated: p.updated, rev: p.rev, tasks, viewers: this.present(pid, me.name) };
  }
  private addTask(me: Me, pid: string, op: Record<string, unknown>, channel: string | null = null) {
    const title = str(op.title, 300).trim();
    if (!title) return;
    const id = /^[A-Za-z0-9-]{8,40}$/.test(str(op.id, 40)) ? str(op.id, 40) : crypto.randomUUID();
    const max = Number(this.rows(`SELECT MAX(pos) AS m FROM ptask WHERE project = ?`, pid)[0].m ?? 0);
    const status = ["todo", "doing", "done"].includes(String(op.status)) ? String(op.status) : "todo";
    const who = this.active().find((m) => m.uid === op.who);
    this.sql.exec(`INSERT OR IGNORE INTO ptask (id, project, title, status, assignee, due, notes, pos, updated, by, who, channel) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      id, pid, title, status, who ? (who.name as string) : str(op.assignee, 40), str(op.due, 30), str(op.notes, 10_000), max + 1, Date.now(), me.name, who ? (who.uid as string) : null, channel);
    this.sql.exec(`UPDATE project SET rev = rev + 1, updated = ? WHERE id = ?`, Date.now(), pid);
    this.log(me, "added", title, "task", id, channel);
    if (who && who.uid !== me.uid) this.ctx.waitUntil(this.tellAssigned(me, who, title));
  }
  private async tellAssigned(me: Me, who: Row, title: string): Promise<void> {
    if (who.notify === "none") return;
    await pushPerson(this.env, who.sub as string, { aps: { alert: { title: this.name, body: `${me.name} gave you a task: ${title}`.slice(0, 180) }, sound: "default" }, keel: "team", space: this.id });
  }

  private projects(me: Me, method: string, pid: string | undefined, tail: string | undefined, b: Record<string, unknown>, url: URL): Response {
    if (!pid) {
      if (me.role === "guest") return method === "GET" ? json([]) : no("Guests can't add projects.");
      if (method === "GET") {
        const rows = this.rows(`SELECT p.id, p.name, p.updated, p.rev,
            SUM(CASE WHEN t.status = 'todo' THEN 1 ELSE 0 END) AS todo,
            SUM(CASE WHEN t.status = 'doing' THEN 1 ELSE 0 END) AS doing,
            SUM(CASE WHEN t.status = 'done' THEN 1 ELSE 0 END) AS done
          FROM project p LEFT JOIN ptask t ON t.project = p.id WHERE p.id != ? GROUP BY p.id ORDER BY p.updated DESC`, TASKS);
        return json(rows.map((r) => ({ id: r.id, name: r.name, updated: r.updated, rev: r.rev, todo: r.todo ?? 0, doing: r.doing ?? 0, done: r.done ?? 0 })));
      }
      const name = str(b.name, 120).trim();
      if (method !== "POST" || !name) return no("name the project", 400);
      const id = hex(8), now = Date.now();
      this.sql.exec(`INSERT INTO project VALUES (?, ?, ?, ?, ?, ?, 1)`, id, name, str(b.notes, 10_000), me.name, now, now);
      for (const t of Array.isArray(b.tasks) ? b.tasks.slice(0, 300) : []) if (t && typeof t === "object") this.addTask(me, id, t as Record<string, unknown>);
      this.log(me, "added", name, "project", id);
      return json(this.projectState(id, me));
    }
    const exists = this.rows(`SELECT rev FROM project WHERE id = ?`, pid)[0];
    if (!exists) return no("not found", 404);
    if (method === "GET") {
      if (me.role === "guest") return no("Guests only see their channels.");
      const since = Number(url.searchParams.get("since") ?? 0);
      if (since && since === exists.rev) return json({ unchanged: true, rev: exists.rev, viewers: this.present(pid, me.name) });
      return json(this.projectState(pid, me));
    }
    if (method !== "POST" || tail !== "ops") return no("not found", 404);
    const now = Date.now();
    let touched = false;
    for (const op of (Array.isArray(b.ops) ? (b.ops as Record<string, unknown>[]) : []).slice(0, 300)) {
      const tid = String(op.id ?? "");
      const t = this.rows(`SELECT * FROM ptask WHERE id = ? AND project = ?`, tid, pid)[0];
      if (t && !this.seesTask(me, t)) continue;
      if (me.role === "guest" && !(op.op === "set" && op.field === "status" && t)) continue;
      switch (op.op) {
        case "add": this.addTask(me, pid, op); break;
        case "set": {
          const field = String(op.field);
          if (!t || !["title", "status", "assignee", "due", "notes", "who"].includes(field)) break;
          const value = str(op.value, field === "notes" ? 10_000 : 300);
          if (field === "status" && !["todo", "doing", "done"].includes(value)) break;
          if (field === "title" && !value.trim()) break;
          if (field === "who" || field === "assignee") {
            const p = this.active().find((m) => (field === "who" ? m.uid === value : m.name === value));
            this.sql.exec(`UPDATE ptask SET who = ?, assignee = ?, updated = ?, by = ? WHERE id = ?`, p ? p.uid : null, p ? p.name : field === "assignee" ? value.slice(0, 40) : "", now, me.name, tid);
            if (p && p.uid !== me.uid && p.uid !== t.who) this.ctx.waitUntil(this.tellAssigned(me, p, t.title as string));
          } else {
            this.sql.exec(`UPDATE ptask SET ${field} = ?, updated = ?, by = ? WHERE id = ?`, value, now, me.name, tid);
            if (field === "status" && value === "done" && t.status !== "done") this.log(me, "finished", t.title as string, "task", tid, t.channel as string | null);
          }
          touched = true;
          break;
        }
        case "move": if (typeof op.pos === "number") this.sql.exec(`UPDATE ptask SET pos = ?, updated = ?, by = ? WHERE id = ? AND project = ?`, op.pos, now, me.name, tid, pid); break;
        case "delete": this.sql.exec(`DELETE FROM ptask WHERE id = ? AND project = ?`, tid, pid); touched = true; break;
        case "rename": { const name = str(op.name, 120).trim(); if (name && pid !== TASKS) this.sql.exec(`UPDATE project SET name = ? WHERE id = ?`, name, pid); break; }
        case "notes": this.sql.exec(`UPDATE project SET notes = ? WHERE id = ?`, str(op.notes, 10_000), pid); break;
        case "deleteProject":
          if (pid === TASKS) break;
          this.sql.exec(`DELETE FROM ptask WHERE project = ?`, pid);
          this.sql.exec(`DELETE FROM project WHERE id = ?`, pid);
          return json({ deleted: true });
      }
      // The same task shown in a channel changes there too.
      if (touched && tid) {
        const cards = this.rows(`SELECT id FROM msg WHERE item LIKE ?`, `%"ref":"${tid.replace(/[^A-Za-z0-9-]/g, "")}"%`);
        for (const c of cards) this.sql.exec(`UPDATE msg SET rev = ? WHERE id = ?`, this.rev(), c.id);
      }
    }
    this.sql.exec(`UPDATE project SET rev = rev + 1, updated = ? WHERE id = ?`, now, pid);
    return json(me.role === "guest" ? { ok: true } : this.projectState(pid, me));
  }

  // ---- Everything else that's shared

  private save(me: Me, id: string, kind: string, title: string, data: unknown, channel: string | null, perm: string) {
    const now = Date.now();
    this.sql.exec(`INSERT OR IGNORE INTO item VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`, id, kind, title, JSON.stringify(data ?? {}), channel, perm === "view" ? "view" : "edit", me.uid || null, me.name, now, now);
    this.log(me, "shared", title, kind, id, channel);
  }
  private where(me: Me, b: Record<string, unknown>): string | null | undefined {
    const c = str(b.channel, 40);
    if (!c) return me.role === "guest" ? undefined : null;
    return this.inChannel(me, c) ? c : undefined;
  }

  private async addPage(me: Me, b: Record<string, unknown>): Promise<Response> {
    const channel = this.where(me, b);
    if (channel === undefined) return no("Pick a channel you're in.");
    const pid = hex(16), title = str(b.title, 200) || "Untitled";
    const blocks = Array.isArray(b.blocks) ? b.blocks.slice(0, 2000) : [];
    const doc = this.env.DOCS.get(this.env.DOCS.idFromName(pid));
    await doc.start(pid, title, blocks as { id: string }[], this.locked ? this.id : null);
    if (channel && !this.inChannel(me, channel)) { await doc.erase(pid); return no("That channel is gone.", 404); }   // deleted meanwhile
    this.save(me, pid, b.kind === "meeting" ? "meeting" : "note", title, {}, channel, str(b.perm, 5));
    return json({ id: pid });
  }

  private async items(me: Me, method: string, iid: string | undefined, b: Record<string, unknown>): Promise<Response> {
    if (!iid) {
      if (method === "GET") return json(this.rows(`SELECT * FROM item ORDER BY updated DESC LIMIT 1000`).filter((i) => this.sees(me, i)).map((i) => this.item(me, i)));
      const it = cleanItem(b);
      const channel = this.where(me, b);
      if (!it || ["task", "note", "file", "project"].includes(it.kind)) return no("bad item", 400);
      if (channel === undefined) return no("Pick a channel you're in.");
      const id = hex(8);
      this.save(me, id, it.kind, it.title, it.data ?? { body: it.body, items: it.items }, channel, str(b.perm, 5));
      return json(this.item(me, this.rows(`SELECT * FROM item WHERE id = ?`, id)[0]));
    }
    const i = this.rows(`SELECT * FROM item WHERE id = ?`, iid)[0];
    if (!i || !this.sees(me, i)) return no("not found", 404);
    if (method === "GET") return json(this.item(me, i));
    if (b.delete === true) {
      if (!this.boss(me) && i.uid !== me.uid) return no("Only the person who shared this, or an admin, can remove it.");
      this.sql.exec(`DELETE FROM chunk WHERE file = ?`, iid);
      this.sql.exec(`DELETE FROM item WHERE id = ?`, iid);
      if (i.kind === "note" || i.kind === "meeting") await this.env.DOCS.get(this.env.DOCS.idFromName(iid)).erase(iid);
      return json({ ok: true });
    }
    if (!this.edits(me, i)) return no("You can view this, not change it.");
    const title = str(b.title, 200).trim() || (i.title as string);
    const data = b.data !== undefined && JSON.stringify(b.data).length <= 60_000 && i.kind !== "file" ? JSON.stringify(b.data) : (i.data as string);
    const perm = (b.perm === "view" || b.perm === "edit") && (this.boss(me) || i.uid === me.uid) ? b.perm : (i.perm as string);
    this.sql.exec(`UPDATE item SET title = ?, data = ?, perm = ?, updated = ? WHERE id = ?`, title, data, perm, Date.now(), iid);
    this.log(me, "edited", title, i.kind as string, iid, i.channel as string | null);
    return json(this.item(me, this.rows(`SELECT * FROM item WHERE id = ?`, iid)[0]));
  }

  private async file(me: Me, req: Request, fid: string | undefined, url: URL): Promise<Response> {
    if (req.method === "POST") {
      const channel = this.where(me, { channel: url.searchParams.get("channel") });
      if (channel === undefined || !me.sub) return no("Pick a channel you're in.");
      if (Number(req.headers.get("content-length") ?? 0) > MAX_FILE) return no("Files can be up to 10 MB.", 413);
      const bytes = new Uint8Array(await req.arrayBuffer());
      if (!bytes.length || bytes.length > MAX_FILE) return no("Files can be up to 10 MB.", 413);
      const used = Number(this.rows(`SELECT SUM(LENGTH(data)) AS n FROM chunk`)[0].n ?? 0);
      if (used + bytes.length > MAX_FILES) return no("This team's 200 MB for files is full.", 413);
      const id = hex(8);
      for (let n = 0; n * CHUNK < bytes.length; n++) this.sql.exec(`INSERT INTO chunk VALUES (?, ?, ?)`, id, n, bytes.slice(n * CHUNK, (n + 1) * CHUNK).buffer);
      this.save(me, id, "file", str(url.searchParams.get("name"), 160) || "File", { size: bytes.length, type: str(url.searchParams.get("type"), 100) }, channel, "view");
      return json(this.item(me, this.rows(`SELECT * FROM item WHERE id = ?`, id)[0]));
    }
    const i = this.rows(`SELECT * FROM item WHERE id = ? AND kind = 'file'`, fid ?? "")[0];
    if (!i || !this.sees(me, i)) return no("not found", 404);
    const parts = this.rows(`SELECT data FROM chunk WHERE file = ? ORDER BY n`, i.id).map((r) => new Uint8Array(r.data as ArrayBuffer));
    const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let at = 0;
    for (const p of parts) { out.set(p, at); at += p.length; }
    // Always a download: a file someone uploaded must never run as a page on this server.
    return new Response(out, { headers: { "content-type": "application/octet-stream", "content-disposition": "attachment", "x-content-type-options": "nosniff", "cache-control": "private, no-store" } });
  }

  // ---- Training together: only what each person turned on

  private train(me: Me, method: string, b: Record<string, unknown>, url: URL): Response {
    if (!me.sub || me.role === "guest") return no("Guests only see their channels.");
    const share = parse<{ count?: boolean; workouts?: boolean }>(this.member(me.sub)!.share, {});
    if (method === "POST") {
      if (!share.count && !share.workouts) return json({ ok: true, shared: false });
      const id = str(b.id, 40);
      if (!/^[A-Za-z0-9-]{8,40}$/.test(id)) return no("bad workout", 400);
      const full = share.workouts && b.data !== undefined && JSON.stringify(b.data).length <= 60_000;
      this.sql.exec(`INSERT INTO workout VALUES (?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET at = excluded.at, minutes = excluded.minutes, name = excluded.name, data = excluded.data WHERE uid = excluded.uid`,
        id, me.uid, Number(b.at) || Date.now(), Math.min(1440, Math.max(0, Number(b.minutes) || 0)), full ? str(b.name, 80) : "", full ? JSON.stringify(b.data) : null);
      this.sql.exec(`DELETE FROM workout WHERE at < ?`, Date.now() - 400 * 86_400_000);
      return json({ ok: true, shared: true });
    }
    const from = Number(url.searchParams.get("from") ?? 0) || Date.now() - 7 * 86_400_000;
    const counts = new Map(this.rows(`SELECT uid, COUNT(*) AS n FROM workout WHERE at >= ? GROUP BY uid`, from).map((r) => [r.uid, Number(r.n)]));
    const people = this.active().filter((m) => m.role !== "guest").map((m) => ({
      id: m.uid, name: m.name, sharing: !!parse<{ count?: boolean; workouts?: boolean }>(m.share, {}).count || !!parse<{ workouts?: boolean }>(m.share, {}).workouts,
      count: counts.get(m.uid as string) ?? 0, health: parse<unknown>(m.health, null),
    }));
    const workouts = this.rows(`SELECT w.*, m.name AS who FROM workout w JOIN member m ON m.uid = w.uid WHERE w.data IS NOT NULL AND m.status = 'active' ORDER BY w.at DESC LIMIT 40`)
      .map((w) => ({ id: w.id, uid: w.uid, by: w.who, at: w.at, minutes: w.minutes, name: w.name, data: parse<unknown>(w.data, null) }));
    return json({ goal: this.settings.goal, total: people.reduce((n, p) => n + p.count, 0), people, workouts });
  }
}
