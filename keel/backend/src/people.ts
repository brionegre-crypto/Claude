import type { Env } from "./index";
import { apnsReady, providerToken } from "./push";

/** Things kept per person (not per team): the teams they're in and the devices that get their alerts. */
export type SpaceRef = { id: string; name: string; url: string; kind?: "team" | "dm" };
export type Device = { token: string; sandbox: boolean; at: number };
export const TOPIC = "com.briangreenejr.keel";

export async function getJSON<T>(env: Env, key: string, fallback: T): Promise<T> {
  return ((await env.KEEL.get(key, "json")) as T | null) ?? fallback;
}

export async function addSpace(env: Env, sub: string, ref: SpaceRef): Promise<void> {
  const mine = await getJSON<SpaceRef[]>(env, `cspaces:${sub}`, []);
  await env.KEEL.put(`cspaces:${sub}`, JSON.stringify([ref, ...mine.filter((s) => s.id !== ref.id)].slice(0, 200)));
}

export async function dropSpace(env: Env, sub: string, id: string): Promise<void> {
  const mine = await getJSON<SpaceRef[]>(env, `cspaces:${sub}`, []);
  if (mine.some((s) => s.id === id)) await env.KEEL.put(`cspaces:${sub}`, JSON.stringify(mine.filter((s) => s.id !== id)));
}

/** Sends one alert to these devices. Returns the tokens Apple says are gone. */
export async function pushAll(env: Env, devices: { token: string; sandbox: boolean }[], payload: unknown): Promise<string[]> {
  if (!devices.length || !apnsReady(env)) return [];
  const jwt = await providerToken(env);
  const body = JSON.stringify(payload);
  const gone: string[] = [];
  await Promise.all(devices.map(async (d) => {
    const host = d.sandbox ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const r = await fetch(`https://${host}/3/device/${d.token}`, {
      method: "POST",
      headers: { authorization: `bearer ${jwt}`, "apns-topic": TOPIC, "apns-push-type": "alert", "apns-priority": "10", "content-type": "application/json" },
      body,
    }).catch(() => null);
    if (r?.status === 410) gone.push(d.token);
  }));
  return gone;
}

/** Alerts one person on all their devices, forgetting devices Keel was removed from. */
export async function pushPerson(env: Env, sub: string, payload: unknown, except = ""): Promise<string[]> {
  const devices = await getJSON<Device[]>(env, `cpush:${sub}`, []);
  const to = devices.filter((d) => d.token !== except);
  const gone = await pushAll(env, to, payload);
  if (gone.length) await env.KEEL.put(`cpush:${sub}`, JSON.stringify(devices.filter((d) => !gone.includes(d.token))));
  return to.map((d) => d.token);
}
