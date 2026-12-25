// Runs the server locally and checks what the Claude connector may change.
import { spawn, execFileSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";

const dir = mkdtempSync(join(tmpdir(), "keel-")), port = 8798, base = `http://127.0.0.1:${port}`;
const kv = { owner_sub: "boss", "session:ks_boss": JSON.stringify({ sub: "boss", at: 1 }) };
writeFileSync(join(dir, "kv.json"), JSON.stringify(Object.entries(kv).map(([key, value]) => ({ key, value }))));
execFileSync("npx", ["wrangler", "kv", "bulk", "put", join(dir, "kv.json"), "--binding", "KEEL", "--local", "--persist-to", dir], { stdio: "pipe" });
const server = spawn("npx", ["wrangler", "dev", "--local", "--port", String(port), "--persist-to", dir, "--inspector-port", "9331", "--var", "KEEL_MCP_TOKEN:local-test"], { stdio: "pipe", detached: true });
let logs = ""; server.stdout.on("data", (d) => (logs += d)); server.stderr.on("data", (d) => (logs += d));

const send = async (token, path, body) => {
  const r = await fetch(base + path, { method: body ? "POST" : "GET", headers: { authorization: `Bearer ${token}`, "content-type": "application/json" }, body: body && JSON.stringify(body) });
  const t = await r.text(); assert.equal(r.status, 200, `${path} → ${r.status} ${t.slice(0, 200)}`);
  try { return JSON.parse(t); } catch { return t; }
};
const tool = async (name, args = {}) => (await send("local-test", "/mcp", { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name, arguments: args } })).result.content[0].text;
const queued = () => send("ks_boss", "/actions");
const phone = (extra) => send("ks_boss", "/snapshot", {
  tasks: [["Mop floors", "Household"], ["Mop floors and stairs", "Household"], ["Empty trash", "Bathroom"], ["Empty trash", "Kitchen"]].map(([title, list]) => ({ title, list, energy: "Steady", steps: [] })),
  routines: [{ id: "r1", name: "Morning", start: "06:45", days: [], steps: [{ title: "Water", minutes: 2 }] }, ...["r2", "r3"].map((id) => ({ id, name: "Night", start: "", days: [], steps: [{ title: "Bed", minutes: 5 }] }))], ...extra });

try {
  for (let i = 0; i < 120; i++) { try { await fetch(base + "/privacy"); break; } catch { await new Promise((r) => setTimeout(r, 500)); } }
  const mop = { tasks: [{ title: "Mop floors" }] };
  const evening = { name: "Evening", start: "20:30", days: ["fri", "mon"], steps: [{ title: "Tidy up", minutes: 10 }, { title: "Bed" }] };

  // An older Keel, or a switch turned off: nothing is queued.
  await phone({});
  assert.match(await tool("delete_tasks", mop), /needs updating/);
  await phone({ can: { delete_tasks: false, add_routine: false } });
  assert.match(await tool("delete_tasks", mop), /turned this off/);
  assert.match(await tool("add_routine", evening), /turned this off/);
  assert.deepEqual(await queued(), []);

  await phone({ can: { delete_tasks: true, add_routine: true } });
  // Exact titles only; a title in two lists needs the list.
  assert.match(await tool("delete_tasks", { tasks: [{ title: "Mop" }, { title: "" }, { title: "Empty trash" }] }), /^Nothing deleted/);
  assert.match(await tool("delete_tasks", {}), /^Nothing deleted/);
  assert.deepEqual(await queued(), []);
  const said = await tool("delete_tasks", { tasks: [{ title: "mop floors " }, { title: "Empty trash", list: "Kitchen" }, { title: "Nope" }] });
  assert.match(said, /To be deleted \(2\)/); assert.match(said, /"Nope"/);
  assert.deepEqual((await queued()).map((a) => [a.type, a.args]), [["delete_tasks", { tasks: [{ title: "Mop floors", list: "Household" }, { title: "Empty trash", list: "Kitchen" }] }]]);

  assert.equal(JSON.parse(await tool("list_routines"))[0].name, "Morning");
  assert.match(await tool("add_routine", { ...evening, name: "morning" }), /already a routine/);
  assert.match(await tool("add_routine", { ...evening, start: "8:30 PM" }), /HH:MM/);
  assert.match(await tool("add_routine", { ...evening, days: ["someday"] }), /days must be/);
  assert.match(await tool("add_routine", { name: "Empty", steps: [] }), /at least one step/);
  await tool("add_routine", evening);
  assert.deepEqual((await queued()).map((a) => a.args), [{ name: "Evening", steps: [{ title: "Tidy up", minutes: 10 }, { title: "Bed", minutes: 5 }], start: 1230, days: [2, 6] }]);

  // Deleting routines: exact names, and an id when two share one. The old name is free again straight away.
  assert.match(await tool("delete_routines", { routines: [{ name: "Morning" }] }), /needs updating/);
  await phone({ can: { delete_routines: false } });
  assert.match(await tool("delete_routines", { routines: [{ name: "Morning" }] }), /turned this off/);
  await phone({ can: { delete_routines: true, add_routine: true } });
  assert.match(await tool("delete_routines", { routines: [{ name: "Morn" }, { name: "Night" }, { name: "Morning", id: "r2" }] }), /^Nothing deleted/);
  assert.deepEqual(await queued(), []);
  assert.match(await tool("delete_routines", { routines: [{ name: "morning" }, { name: "Night", id: "r3" }] }), /To be deleted \(2\)/);
  assert.match(await tool("add_routine", { ...evening, name: "Night" }), /already a routine/);        // r2 still has that name
  assert.match(await tool("add_routine", { ...evening, name: "Morning" }), /^Queued/);
  const swap = await queued();
  assert.deepEqual(swap.map((a) => a.type), ["delete_routines", "add_routine"]);
  assert.deepEqual(swap[0].args, { routines: [{ id: "r1", name: "Morning" }, { id: "r3", name: "Night" }] });

  // Tools from before still work the same.
  assert.match(await tool("add_task", { title: "Call Sam" }), /^Queued/);
  assert.deepEqual((await queued())[0].args, { title: "Call Sam" });
  console.log("connector: all checks passed");
} catch (e) {
  console.error(e.message, "\n", logs.split("\n").filter((l) => /error|exception/i.test(l)).slice(-15).join("\n"));
  process.exitCode = 1;
} finally { process.kill(-server.pid); }
