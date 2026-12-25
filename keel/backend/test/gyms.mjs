// Runs the server locally and checks the shared gym equipment database.
import { spawn, execFileSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import assert from "node:assert/strict";

const dir = mkdtempSync(join(tmpdir(), "keel-")), port = 8796, base = `http://127.0.0.1:${port}`;
const kv = { owner_sub: "boss" };
for (const p of ["boss", "ann", "ben"]) { kv[`session:ks_${p}`] = JSON.stringify({ sub: p, at: 1 }); kv[`member:${p}`] = JSON.stringify({ at: 1 }); }
writeFileSync(join(dir, "kv.json"), JSON.stringify(Object.entries(kv).map(([key, value]) => ({ key, value }))));
execFileSync("npx", ["wrangler", "kv", "bulk", "put", join(dir, "kv.json"), "--binding", "KEEL", "--local", "--persist-to", dir], { stdio: "pipe" });
const server = spawn("npx", ["wrangler", "dev", "--local", "--port", String(port), "--persist-to", dir, "--inspector-port", "9333"], { stdio: "pipe", detached: true });
const call = async (who, method, path, body) => {
  const r = await fetch(base + path, { method, headers: { authorization: `Bearer ks_${who}`, "content-type": "application/json" }, body: body && JSON.stringify(body) });
  return { status: r.status, ...(await r.json().catch(() => ({}))) };
};
const key = "irongym@40.123,-75.456", q = "/gyms?key=" + encodeURIComponent(key);
const say = async (who, method, path, body) => { const r = await call(who, method, path, body); assert.equal(r.status, 200, JSON.stringify(r)); return [r.gear.sort(), r.lists]; };
try {
  for (let i = 0; i < 120; i++) { try { await fetch(base + "/privacy"); break; } catch { await new Promise((r) => setTimeout(r, 500)); } }
  assert.equal((await call("nobody", "GET", q)).status, 401);
  assert.equal((await call("ann", "GET", "/gyms?key=../secret")).status, 400);
  assert.deepEqual(await say("ann", "GET", q), [[], 0]);
  assert.deepEqual(await say("boss", "POST", "/gyms", { key, name: "Iron Gym", gear: ["rack", "sled", "rack", "<b>"] }), [["rack", "sled"], 1]);
  // Most people have to agree.
  assert.deepEqual(await say("ann", "POST", "/gyms", { key, name: "Iron Gym", gear: ["rack", "cable"] }), [["rack"], 2]);
  assert.deepEqual(await say("ben", "POST", "/gyms", { key, name: "x", gear: ["rack", "cable"] }), [["cable", "rack"], 3]);
  // Sending again replaces your own list; it never counts twice.
  assert.deepEqual(await say("ben", "POST", "/gyms", { key, name: "x", gear: ["rack"] }), [["rack"], 3]);
  assert.deepEqual(await say("ben", "POST", "/gyms", { key }), [["rack"], 3]);              // the app's way to look
  assert.deepEqual(await say("ben", "POST", "/gyms", { key, remove: true }), [["rack"], 2]);   // and to take it back
  assert.deepEqual(await say("ben", "DELETE", q), [["rack"], 2]);
  assert.deepEqual(await say("ann", "GET", q), [["rack"], 2]);
  // Deleting an account takes its list out of the counts too.
  assert.equal((await call("ann", "DELETE", "/auth/account")).status, 200);
  assert.deepEqual(await say("boss", "GET", q), [["rack", "sled"], 1]);
  console.log("gyms: ok");
} finally { try { process.kill(-server.pid); } catch {} }
