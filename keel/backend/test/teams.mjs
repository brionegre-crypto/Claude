// Runs the server locally (nothing leaves this machine) and checks who can see and change what in a team.
//   npm test
import { spawn, execFileSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";

const dir = mkdtempSync(join(tmpdir(), "keel-")), port = 8799, base = `http://127.0.0.1:${port}`;
const old = "a".repeat(32), page = "b".repeat(32), gone = "c".repeat(32);
const kv = { owner_sub: "boss" };
for (const p of ["boss", "sam", "jo", "alex", "eve"]) kv[`session:ks_${p}`] = JSON.stringify({ sub: p, at: 1 });
["sam", "jo", "alex"].forEach((p, i) => { kv[`crew:${p}`] = JSON.stringify({ name: p, code: `CODE2${"ABC"[i]}`, findable: false, since: 1 }); kv[`crewcode:CODE2${"ABC"[i]}`] = p; });
// A shared space from before teams, with two people and a page.
kv[`space:${old}`] = JSON.stringify({ name: "Family", pages: [{ id: page, title: "Trip" }], lists: [], members: ["sam", "jo"], crew: ["sam", "jo"] });
kv[`spage:${page}`] = JSON.stringify({ title: "Trip", blocks: [{ id: "x1", text: "hi" }], version: 1, updated: 1 });
for (const p of ["sam", "jo"]) kv[`cspaces:${p}`] = JSON.stringify([{ id: old, name: "Family", url: "u" }]);
writeFileSync(join(dir, "kv.json"), JSON.stringify(Object.entries(kv).map(([key, value]) => ({ key, value }))));
execFileSync("npx", ["wrangler", "kv", "bulk", "put", join(dir, "kv.json"), "--binding", "KEEL", "--local", "--persist-to", dir], { stdio: "pipe" });
const server = spawn("npx", ["wrangler", "dev", "--local", "--port", String(port), "--persist-to", dir], { stdio: "pipe", detached: true });
let logs = ""; server.stdout.on("data", (d) => (logs += d)); server.stderr.on("data", (d) => (logs += d));

const call = async (who, path, body, method) => {
  const r = await fetch(base + path, { method: method ?? (body === undefined ? "GET" : "POST"),
    headers: { ...(who ? { authorization: `Bearer ks_${who}` } : {}), "content-type": "application/json", "x-keel-me": "sam" }, body: body === undefined ? undefined : typeof body === "string" ? body : JSON.stringify(body) });
  const t = await r.text(); let j; try { j = JSON.parse(t); } catch { j = t; }
  return { s: r.status, j };
};
const ok = async (...a) => { const r = await call(...a); assert.equal(r.s, 200, `${a[0]} ${a[1]} → ${r.s} ${JSON.stringify(r.j).slice(0, 200)}`); return r.j; };
const refused = async (...a) => { const r = await call(...a); assert.ok([401, 403, 404, 409, 413].includes(r.s), `${a[0]} ${a[1]} should be refused, got ${r.s}`); };

try {
  for (let i = 0; i < 120; i++) { try { await fetch(base + "/privacy"); break; } catch { await new Promise((r) => setTimeout(r, 500)); } }
  const S = `/space/${old}`;

  // Older Keel, link only: everything it did before still works.
  assert.deepEqual((await ok(null, S)).pages, [{ id: page, title: "Trip" }]);
  await ok(null, `${S}/chat`, { by: "jo", text: "from the old app" });
  assert.equal((await ok(null, `${S}/chat?after=0`)).messages[0].by, "jo");
  const pr = await ok(null, `${S}/projects`, { by: "jo", name: "Garage" });
  assert.equal((await ok(null, `${S}/projects/${pr.id}/ops`, { by: "jo", ops: [{ op: "add", title: "Sweep", assignee: "sam" }] })).tasks[0].assignee, "sam");
  assert.equal((await ok(null, `/spage/${page}`)).title, "Trip");
  assert.equal((await ok("sam", "/crew/spaces")).spaces.length, 1);

  // One person in the new Keel: still open for the other. Locked: the link alone is worth nothing.
  let home = (await ok("sam", "/crew/home")).teams[0];
  assert.equal(home.locked, false); assert.deepEqual(home.waiting, ["jo"]); assert.equal(home.me.role, "owner");
  assert.equal(home.channels[0].last.text, "from the old app");
  await refused("jo", `${S}/settings?v=2`, { lock: true });
  await ok("sam", `${S}/settings?v=2`, { lock: true });
  await new Promise((r) => setTimeout(r, 300));
  for (const p of [S, `${S}/chat`, `${S}/projects`, `${S}/changes`, `/spage/${page}`]) { await refused(null, p); await refused("eve", p); }
  await refused("eve", `${S}/chat?v=2`, { text: "let me in" });
  await refused(null, `/spage/${page}/ops`, { upserts: [{ id: "x1", text: "defaced" }] });
  assert.equal((await ok("jo", `/spage/${page}`)).blocks[0].text, "hi");

  // A new team is private from the start; names can't be forged.
  const t = await ok("sam", "/space", { name: "Studio", by: "sam", v: 2 }), T = `/space/${t.id}`;
  await refused(null, T); await refused("jo", `${T}?v=2`);
  assert.equal((await ok("sam", `${T}/chat?v=2`, { by: "boss", text: "hello" })).by, "sam");

  // Joining by link waits for an admin; members can't approve or promote.
  assert.equal((await ok("jo", "/crew/spaces", { id: t.id, name: "jo" })).pending, true);
  await refused("jo", `${T}/chat?v=2`);
  let team = await ok("sam", `${T}?v=2`);
  const uid = (n) => team.people.find((p) => p.name === n).id;
  assert.ok(!JSON.stringify(team).includes('"sub"'), "account ids never leave the server");
  await ok("sam", `${T}/people/${uid("jo")}?v=2`, { approve: true });
  await ok("jo", `${T}/chat?v=2`);
  await refused("jo", `${T}/people/${uid("jo")}?v=2`, { role: "admin" });
  await refused("jo", "/crew/invite", { space: t.id, code: "CODE2C" });

  // Channels, unread counts, mentions, threads, reactions, edits.
  const jo = uid("jo");
  team = await ok("sam", `${T}/channels?v=2`, { name: "#leads", private: true });
  const secret = team.channels.find((c) => c.name === "leads").id;
  await ok("sam", `${T}/chat?v=2`, { channel: secret, text: "budget" });
  await refused("jo", `${T}/chat?v=2&channel=${secret}`);
  assert.equal((await ok("jo", `${T}?v=2`)).channels.length, 1);
  const m = await ok("sam", `${T}/chat?v=2`, { text: "@jo look", mentions: [jo] });
  let view = (await ok("jo", `${T}?v=2`)).channels[0];
  assert.equal(view.mentions, 1); assert.ok(view.unread >= 1);
  const feed = await ok("jo", `${T}/chat?v=2`);
  await ok("jo", `${T}/read?v=2`, { channel: "general", last: feed.last });
  assert.equal((await ok("jo", `${T}?v=2`)).channels[0].unread, 0);
  await ok("jo", `${T}/chat/${m.id}?v=2`, { react: "👍" });
  await ok("jo", `${T}/chat?v=2`, { thread: m.id, text: "on it" });
  const news = await ok("sam", `${T}/chat?v=2&since=${feed.rev}`);
  assert.equal(news.messages.length, 1); assert.equal(news.messages[0].replies, 1); assert.deepEqual(news.messages[0].reactions, [{ emoji: "👍", n: 1, mine: false }]);
  assert.equal((await ok("sam", `${T}/chat?v=2&thread=${m.id}`)).messages.length, 2);
  await refused("jo", `${T}/chat/${m.id}?v=2`, { text: "changed your words" });
  await refused("jo", `${T}/chat/${m.id}?v=2`, { delete: true });

  // A task posted in chat is the same task everywhere.
  const card = await ok("sam", `${T}/chat?v=2`, { text: "", item: { kind: "task", title: "Check pricing", who: jo } });
  assert.equal(card.item.data.status, "todo"); assert.equal(card.item.who, "jo");
  assert.equal((await ok("jo", "/crew/home")).teams.find((x) => x.id === t.id).tasks[0].who, jo);
  await ok("jo", `${T}/projects/${card.item.project}/ops?v=2`, { ops: [{ op: "set", id: card.item.ref, field: "status", value: "done" }] });
  assert.equal((await ok("sam", `${T}/chat?v=2`)).messages.at(-1).item.data.status, "done");
  assert.ok((await ok("sam", `${T}?v=2`)).changes.some((c) => c.what === "finished" && c.by === "jo"));

  await ok("sam", `${T}/chat?v=2`, { channel: secret, text: "", item: { kind: "task", title: "Cut costs" } });
  assert.ok(!JSON.stringify(await ok("jo", "/crew/home")).includes("Cut costs"), "a private channel's task stays there");
  assert.ok(!JSON.stringify(await ok("jo", `${T}/projects/0000000000000000?v=2`)).includes("Cut costs"));
  assert.ok(JSON.stringify(await ok("sam", `${T}/projects/0000000000000000?v=2`)).includes("Cut costs"));

  // View only means view only; private-channel things stay there.
  const note = await ok("sam", `${T}/page?v=2`, { title: "Plan", blocks: [{ id: "p1", text: "one" }], perm: "view" });
  assert.equal((await ok("jo", `/spage/${note.id}`)).canEdit, false);
  await refused("jo", `/spage/${note.id}/ops`, { upserts: [{ id: "p1", text: "two" }] });
  await ok("sam", `/spage/${note.id}/ops`, { by: "jo", upserts: [{ id: "p1", text: "two" }] });
  assert.equal((await ok("jo", `/spage/${note.id}`)).lastBy, "sam");
  const hidden = await ok("sam", `${T}/items?v=2`, { kind: "event", title: "Offsite", data: { start: 1 }, channel: secret });
  await refused("jo", `${T}/items/${hidden.id}?v=2`);
  assert.ok(!(await ok("jo", `${T}/items?v=2`)).some((i) => i.id === hidden.id));
  const file = await ok("sam", `${T}/file?v=2&name=a.html&type=text/html`, "<script>1</script>");
  assert.equal((await ok("jo", `${T}/file/${file.id}?v=2`)), "<script>1</script>");
  await refused("eve", `${T}/file/${file.id}?v=2`);
  const l = await ok("sam", "/share/list", { title: "Shop", items: [], space: t.id });
  await ok("jo", `/share/list/${l.id}`); await refused(null, `/share/list/${l.id}`); await refused("eve", `/share/list/${l.id}`);

  // Guests see their channel and nothing else.
  await ok("sam", "/crew/invite", { space: t.id, code: "CODE2C", role: "guest", channels: ["general"] });
  const inv = (await ok("alex", "/crew/invites")).invites[0];
  await ok("alex", `/crew/invites/${inv.id}`, { accept: true });
  await ok("alex", `${T}/chat?v=2`); await refused("alex", `/spage/${note.id}`); await refused("alex", `${T}/train?v=2`);
  assert.equal((await ok("alex", `${T}/projects?v=2`)).length, 0);
  const g = await ok("alex", `${T}?v=2`);
  assert.deepEqual(g.tasks.map((x) => x.title), ["Check pricing"]);

  // Training: nothing is shared until you turn it on, and turning it off takes it back.
  const w = { id: "workout-1", at: Date.now(), minutes: 52, name: "Leg day", data: { exercises: [] } };
  assert.equal((await ok("jo", `${T}/train?v=2`, w)).shared, false);
  await ok("jo", `${T}/me?v=2`, { health: { sleep: 400 } });
  let tr = await ok("sam", `${T}/train?v=2`);
  assert.equal(tr.total, 0); assert.equal(tr.people.find((p) => p.name === "jo").health, null);
  await ok("jo", `${T}/me?v=2`, { share: { count: true, workouts: true, health: false } });
  await ok("jo", `${T}/train?v=2`, w);
  tr = await ok("sam", `${T}/train?v=2`); assert.equal(tr.total, 1); assert.equal(tr.workouts[0].name, "Leg day");
  await ok("jo", `${T}/me?v=2`, { share: { count: true } });
  tr = await ok("sam", `${T}/train?v=2`); assert.equal(tr.total, 1); assert.equal(tr.workouts.length, 0);

  // Direct messages: only with teammates, only the two of you.
  const dm = await ok("jo", "/crew/dm", { space: t.id, member: uid("sam") });
  assert.equal((await ok("sam", "/crew/dm", { space: t.id, member: jo })).id, dm.id);
  await ok("jo", `/space/${dm.id}/chat?v=2`, { text: "psst" });
  assert.equal((await ok("sam", "/crew/home")).teams.find((x) => x.kind === "dm").name, "jo");
  await refused("alex", `/space/${dm.id}?v=2`); await refused("eve", "/crew/dm", { space: t.id, member: jo });
  assert.equal((await ok("sam", "/crew/spaces")).spaces.some((s) => s.id === dm.id), false, "older Keel isn't shown direct messages");

  // Leaving a direct message: the other person can't pull you back, but you can come back, and see what you missed.
  await ok("jo", `/crew/spaces/${dm.id}?v=2`, undefined, "DELETE");
  await refused("jo", `/space/${dm.id}/chat?v=2`);
  await ok("sam", "/crew/dm", { space: t.id, member: jo });
  await ok("sam", `/space/${dm.id}/chat?v=2`, { text: "still there?" });
  await refused("jo", `/space/${dm.id}/chat?v=2`);
  assert.equal((await ok("jo", "/crew/dm", { space: t.id, member: uid("sam") })).id, dm.id);
  assert.equal((await ok("jo", `/space/${dm.id}/chat?v=2`)).messages.length, 2);
  const again = (await ok("jo", "/crew/home")).teams.find((x) => x.id === dm.id);
  assert.equal(again.kind, "dm"); assert.equal(again.channels[0].unread, 1);
  await refused("alex", `/space/${dm.id}?v=2`);
  // Both leave: it's gone, and writing again starts a new, empty one.
  for (const p of ["jo", "sam"]) await ok(p, `/crew/spaces/${dm.id}?v=2`, undefined, "DELETE");
  await ok("jo", "/crew/dm", { space: t.id, member: uid("sam") });
  assert.equal((await ok("jo", `/space/${dm.id}/chat?v=2`)).messages.length, 0);
  assert.equal((await ok("jo", `/space/${dm.id}?v=2`)).kind, "dm");

  // Let into a private channel later: you can read back, but none of it is unread. What comes next is.
  const leads = async (who) => (await ok(who, `${T}?v=2`)).channels.find((c) => c.id === secret);
  await ok("sam", `${T}/channels/${secret}?v=2`, { people: [jo] });
  assert.equal((await leads("jo")).unread, 0);
  assert.ok((await ok("jo", `${T}/chat?v=2&channel=${secret}`)).messages.length >= 2);
  await ok("sam", `${T}/chat?v=2`, { channel: secret, text: "welcome" });
  assert.equal((await leads("jo")).unread, 1);
  await ok("sam", `${T}/channels/${secret}?v=2`, { people: [jo] });
  assert.equal((await leads("jo")).unread, 1, "saving the same people again keeps what's unread");
  // The same for a guest who is given another channel.
  const ops = (await ok("sam", `${T}/channels?v=2`, { name: "ops" })).channels.find((c) => c.name === "ops").id;
  await ok("sam", `${T}/chat?v=2`, { channel: ops, text: "older" });
  const guest = (await ok("sam", `${T}?v=2`)).people.find((p) => p.name === "alex").id;
  await ok("sam", `${T}/people/${guest}?v=2`, { role: "guest", channels: ["general", ops] });
  assert.equal((await ok("alex", `${T}?v=2`)).channels.find((c) => c.id === ops).unread, 0);

  // Deleting a channel takes its pages with it, and leaves everyone else's alone.
  const opsPage = await ok("sam", `${T}/page?v=2`, { title: "Runbook", blocks: [{ id: "r1", text: "x" }], channel: ops });
  const opsMeet = await ok("sam", `${T}/page?v=2`, { title: "Standup", kind: "meeting", blocks: [], channel: ops });
  await ok("sam", `/spage/${opsPage.id}`);
  await ok("sam", `${T}/channels/${ops}?v=2`, { delete: true });
  for (const p of [opsPage, opsMeet]) for (const who of ["sam", null]) assert.equal((await call(who, `/spage/${p.id}`)).s, 404);
  await ok("sam", `/spage/${note.id}`);

  // Inviting again with another role changes the invite that's waiting; an ordinary member can't change an admin's.
  const waits = async () => (await ok("eve", "/crew/invites")).invites;
  const code = (await ok("eve", "/crew/me?name=eve")).code;
  await ok("sam", "/crew/invite", { space: t.id, code, role: "admin" });
  const first = (await waits())[0];
  await ok("sam", "/crew/invite", { space: t.id, code, role: "guest", channels: ["general"] });
  assert.deepEqual((await waits()).map((i) => [i.id, i.role, i.channels]), [[first.id, "guest", ["general"]]]);
  await ok("sam", `${T}/settings?v=2`, { invite: "members" });
  await ok("jo", "/crew/invite", { space: t.id, code });
  assert.equal((await waits())[0].role, "guest");
  await ok("eve", `/crew/invites/${first.id}`, { accept: true, name: "eve" });
  assert.equal((await ok("eve", `${T}?v=2`)).me.role, "guest");
  await ok("eve", `/crew/spaces/${t.id}?v=2`, undefined, "DELETE");

  // Removing someone ends everything at once, and the link doesn't bring them back.
  await ok("sam", `${T}/people/${jo}?v=2`, { remove: true });
  for (const p of [`${T}?v=2`, `${T}/chat?v=2`, `/spage/${note.id}`, `/share/list/${l.id}`, `${T}/file/${file.id}?v=2`]) await refused("jo", p);
  await refused("jo", "/crew/spaces", { id: t.id });
  assert.ok(!(await ok("jo", "/crew/home")).teams.some((x) => x.id === t.id));
  await refused("sam", `${T}/people/${uid("sam")}?v=2`, { remove: true });

  // Removing someone from a team that was still open by link closes the link too.
  await call("boss", "/space", { name: "Open", by: "boss" }).then(async ({ j }) => {
    await ok("eve", "/crew/spaces", { id: j.id, name: "eve" });
    const o = await ok("boss", `/space/${j.id}?v=2`);
    await ok("boss", `/space/${j.id}/people/${o.people.find((p) => p.name === "eve").id}?v=2`, { remove: true });
    await refused("eve", `/space/${j.id}`); await refused(null, `/space/${j.id}`);
  });

  // The owner leaving hands the team on; a deleted account's name goes; the last one out ends the team.
  await ok("sam", "/auth/account", undefined, "DELETE");
  const after = await ok("alex", `${T}?v=2`);
  assert.equal(after.me.role, "owner");
  assert.ok((await ok("alex", `${T}/chat?v=2`)).messages.every((x) => x.by !== "sam"));
  await ok("alex", `/crew/spaces/${t.id}?v=2`, undefined, "DELETE");
  await refused("alex", `${T}?v=2`);
  await refused(null, `/space/${gone}`);
  console.log("teams: all checks passed");
} catch (e) {
  console.error(e.message, "\n", logs.split("\n").filter((l) => /error|exception/i.test(l)).slice(-15).join("\n"));
  process.exitCode = 1;
} finally { process.kill(-server.pid); }
