import { DurableObject } from "cloudflare:workers";
import type { Env } from "./index";

/**
 * A shared page that several people edit at once. One Durable Object per page applies every change in order.
 * The app sends only what it changed (lines added or edited, lines removed, the order it sees), so two people
 * editing different lines both keep their work; on the same line the later save wins. Each person's open page
 * also says which line they're typing in, so others see "Sam is typing" beside it.
 *
 *   GET  /spage/:id                        the page, its version, who's here and who's typing where
 *   POST /spage/:id/ops                    { by, base, title?, upserts?, deletes?, order?, editing? }
 *   POST /spage/:id/here                   { by, editing? }   I'm on this page (and in this line)
 *   PUT  /spage/:id                        older apps: the whole page (their changed lines win, others' new lines stay)
 */
type Block = { id: string; [k: string]: unknown };
type Page = { title: string; blocks: Block[]; version: number; updated: number; lastBy?: string };

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });

export class SharedDoc extends DurableObject<Env> {
  private page: Page | null = null;
  // Who's here: name → last seen, and the line each is in. Kept in memory; a few seconds stale is fine.
  private here = new Map<string, { at: number; editing?: string }>();

  private async load(id: string): Promise<Page | null> {
    if (this.page) return this.page;
    const stored = await this.ctx.storage.get<Page>("page");
    if (stored) { this.page = stored; return stored; }
    if (await this.ctx.storage.get("gone")) return null;      // the plain copy can linger for a minute after it's deleted
    // Pages made before this lived in plain storage: bring them over once.
    const old = await this.env.KEEL.get(`spage:${id}`, "json") as Page | null;
    if (old) { this.page = { ...old, blocks: (old.blocks ?? []) as Block[] }; await this.ctx.storage.put("page", this.page); }
    return this.page;
  }

  private async save(id: string) {
    if (!this.page) return;
    await this.ctx.storage.put("page", this.page);
    // Keep the plain copy current too (the space's "what changed" list reads it).
    await this.env.KEEL.put(`spage:${id}`, JSON.stringify(this.page));
  }

  // ---- Called by the page's team (chat.ts), never straight from the internet

  /** A new page, private to its team from the start. */
  async start(id: string, title: string, blocks: Block[], space: string | null): Promise<void> {
    if (await this.load(id)) return;
    this.page = { title: title.slice(0, 200), blocks: blocks.filter((x) => x && typeof x.id === "string").slice(0, 2000), version: 1, updated: Date.now() };
    if (space) await this.ctx.storage.put("space", space);
    await this.save(id);
  }
  /** From now on only people in this team can open the page. */
  async belongTo(id: string, space: string): Promise<void> {
    await this.load(id);
    await this.ctx.storage.put("space", space);
  }
  async erase(id: string): Promise<void> {
    this.page = null;
    await this.ctx.storage.deleteAll();
    await this.ctx.storage.put("gone", true);
    await this.env.KEEL.delete(`spage:${id}`);
  }

  private mark(by?: string, editing?: string | null) {
    if (!by) return;
    const name = by.slice(0, 40);
    this.here.set(name, { at: Date.now(), editing: editing ?? undefined });
  }

  private state() {
    const now = Date.now();
    const viewers: string[] = [], editing: Record<string, string> = {};
    for (const [n, h] of this.here) {
      if (now - h.at > 15_000) { this.here.delete(n); continue; }
      viewers.push(n);
      if (h.editing) editing[h.editing] = n;
    }
    return { ...this.page!, viewers, editing };
  }

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url);
    const id = url.searchParams.get("page") ?? "";
    const page = await this.load(id);
    if (!page) {
      return json({ error: "not found" }, 404);
    }
    // Pages of a locked team ask the team on every request, so someone who was removed is out at once.
    const space = await this.ctx.storage.get<string>("space");
    const me = req.headers.get("x-keel-me");
    let name: string | null = null, canEdit = true;
    const team = space ? this.env.CHAT.get(this.env.CHAT.idFromName(space)) : null;
    if (space && team) {
      const a = await team.page(space, me, id);
      if (a.can === "no") return json({ error: "You're not in this team." }, 403);
      name = a.name; canEdit = a.can === "edit";
    }
    const changing = req.method === "PUT" || (req.method === "POST" && url.pathname.endsWith("/ops"));
    if (changing && !canEdit) return json({ error: "You can view this page, not change it." }, 403);
    if (changing && space && team) this.ctx.waitUntil(team.pageEdited(space, me, id, page.title));

    if (req.method === "GET") return json({ ...this.state(), canEdit });

    if (req.method === "POST" && url.pathname.endsWith("/here")) {
      const b = (await req.json().catch(() => ({}))) as { by?: string; editing?: string };
      this.mark(name ?? b.by, b.editing);
      return json({ ...this.state(), canEdit });
    }

    if (req.method === "POST" && url.pathname.endsWith("/ops")) {
      const b = (await req.json().catch(() => ({}))) as { by?: string; title?: string; upserts?: Block[]; deletes?: string[]; order?: string[]; editing?: string };
      const byId = new Map(page.blocks.map((x) => [x.id, x]));
      for (const u of (b.upserts ?? []).slice(0, 2000)) if (u && typeof u.id === "string") byId.set(u.id, u);
      for (const d of (b.deletes ?? []).slice(0, 2000)) byId.delete(d);
      // Order: the sender's order for the lines it knows; lines only others have keep their place after their neighbour.
      const theirs = page.blocks.map((x) => x.id);
      const mine = (b.order ?? theirs).filter((x) => byId.has(x));
      const placed = new Set(mine);
      const out = [...mine];
      theirs.forEach((x, i) => {
        if (placed.has(x) || !byId.has(x)) return;
        const prev = theirs.slice(0, i).reverse().find((p) => placed.has(p));
        const at = prev ? out.indexOf(prev) + 1 : 0;
        out.splice(at, 0, x); placed.add(x);
      });
      for (const x of byId.keys()) if (!placed.has(x)) out.push(x);
      page.blocks = out.map((x) => byId.get(x)!).slice(0, 2000);
      if (typeof b.title === "string" && b.title.trim()) page.title = b.title.slice(0, 200);
      page.version += 1;
      page.updated = Date.now();
      const by = name ?? b.by;
      if (by) page.lastBy = by.slice(0, 40);
      this.mark(by, b.editing);
      await this.save(id);
      return json(this.state());
    }

    if (req.method === "PUT") {
      // Older apps send the whole page. Their lines win where they differ; lines others added meanwhile stay.
      const b = (await req.json().catch(() => ({}))) as { title?: string; blocks?: Block[]; base?: number; by?: string };
      let blocks = (b.blocks ?? []).filter((x) => x && typeof x.id === "string");
      if ((b.base ?? 0) < page.version) {
        const mineIds = new Set(blocks.map((x) => x.id));
        blocks = blocks.concat(page.blocks.filter((x) => !mineIds.has(x.id)));
      }
      page.blocks = blocks.slice(0, 2000);
      if (b.title) page.title = b.title.slice(0, 200);
      page.version += 1; page.updated = Date.now();
      const by = name ?? b.by;
      if (by) page.lastBy = by.slice(0, 40);
      this.mark(by);
      await this.save(id);
      return json(this.state());
    }
    return json({ error: "not found" }, 404);
  }
}
