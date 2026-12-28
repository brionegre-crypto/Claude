import Anthropic from "@anthropic-ai/sdk";
import type { Env } from "./index";
import { memberAI, memberLimit } from "./members";

/**
 * Per-task model routing. Apple Intelligence handles high-volume work on the phone, so the cloud
 * only sees heavy or fallback requests. All routes use Claude Opus 5.5; `effort` keeps small jobs cheap.
 * Cost lever (your call): swap "triage"/"summarize" to "claude-haiku-5-5" for ~40x lower cost on
 * devices without Apple Intelligence.
 */
const ROUTES: Record<string, { model: string; effort: "low" | "medium" | "high"; maxTokens: number }> = {
  triage: { model: "claude-opus-5-5", effort: "low", maxTokens: 1024 },
  summarize: { model: "claude-opus-5-5", effort: "low", maxTokens: 1024 },
  draft_reply: { model: "claude-opus-5-5", effort: "medium", maxTokens: 4096 },
  promises: { model: "claude-opus-5-5", effort: "low", maxTokens: 1024 },
  break_down: { model: "claude-opus-5-5", effort: "medium", maxTokens: 2048 },
  plan_day: { model: "claude-opus-5-5", effort: "high", maxTokens: 8192 },
  checklist: { model: "claude-opus-5-5", effort: "low", maxTokens: 2048 },
  test: { model: "claude-opus-5-5", effort: "low", maxTokens: 256 },
  meeting_notes: { model: "claude-opus-5-5", effort: "medium", maxTokens: 8192 },
  translate: { model: "claude-opus-5-5", effort: "low", maxTokens: 16000 },
  answer: { model: "claude-opus-5-5", effort: "low", maxTokens: 1024 },
  reorganize_notes: { model: "claude-opus-5-5", effort: "medium", maxTokens: 16000 },
  // Thinking counts toward maxTokens: at 6,000 a busy plate could be cut off mid-answer.
  meal_photo: { model: "claude-opus-5-5", effort: "high", maxTokens: 16000 },
  gym_photo: { model: "claude-opus-5-5", effort: "medium", maxTokens: 8000 },
};
// Any newer app task the server doesn't know yet still works, on the cheap setting.
const DEFAULT_ROUTE = { model: "claude-opus-5-5", effort: "medium" as const, maxTokens: 4096 };

type AIRequest = { task: string; system: string; user: string; schema: Record<string, unknown>; images?: unknown };

// Photos the app attaches (meal photos): up to 3 JPEGs, base64, each under about 5 MB.
function photos(raw: unknown): string[] {
  if (!Array.isArray(raw)) return [];
  return raw.filter((x): x is string => typeof x === "string" && x.length > 100 && x.length < 7_000_000).slice(0, 3);
}

export async function handleAI(req: Request, env: Env, uid = "owner"): Promise<Response> {
  const body = (await req.json()) as AIRequest;
  if (!body || typeof body.task !== "string" || typeof body.user !== "string") return json({ error: "bad request" }, 400);
  const route = ROUTES[body.task] ?? DEFAULT_ROUTE;

  // Daily quota so a sync bug can never run up your bill.
  // Each member has their own allowance; the owner's is DAILY_AI_LIMIT.
  const key = uid === "owner" ? `quota:${new Date().toISOString().slice(0, 10)}` : `u:${uid}:quota:${new Date().toISOString().slice(0, 10)}`;
  const limit = uid === "owner" ? Number(env.DAILY_AI_LIMIT) : memberLimit(env);
  // Only testers the owner turned on (Settings → Account → Testing group) use the owner's key; everyone else brings their own.
  if (uid !== "owner" && !(await memberAI(env, uid))) return json({ error: "use your own Claude key", ownKey: true }, 403);
  const used = Number((await env.KEEL.get(key)) ?? 0);
  if (used >= limit) return json({ error: "daily AI limit reached" }, 429);
  // KV takes one write a second per key. A burst of requests gets a 429 here, which must never stop the answer itself.
  try { await env.KEEL.put(key, String(used + 1), { expirationTtl: 60 * 60 * 48 }); } catch { /* one uncounted request */ }

  const images = photos(body.images);
  const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY });
  try {
    const response = await client.beta.messages.create({
      model: route.model,
      max_tokens: route.maxTokens,
      // Server-side refusal fallback: if a safety classifier declines, the API re-runs on a suitable model.
      betas: ["server-side-fallback-2026-07-01"],
      fallbacks: "default",
      system: body.system,
      output_config: {
        effort: route.effort,
        format: { type: "json_schema", schema: body.schema },
      },
      messages: [{
        role: "user",
        content: images.length === 0 ? body.user : [
          ...images.map((data) => ({ type: "image" as const, source: { type: "base64" as const, media_type: "image/jpeg" as const, data } })),
          { type: "text" as const, text: body.user },
        ],
      }],
    });

    const stop = response.stop_reason ?? "unknown";
    if (stop === "refusal") return json({ stop_reason: stop, json: null, saw_images: images.length });
    const text = response.content.find((b: { type: string }) => b.type === "text") as { text: string } | undefined;
    // saw_images tells the app the photo really reached the model (an older server would answer without it).
    return json({ stop_reason: stop, json: parsed(text?.text), saw_images: images.length });
  } catch (err) {
    if (err instanceof Anthropic.RateLimitError) return json({ error: "rate limited" }, 429);
    // Out of prepaid credit comes back as a plain 400; say so, so the app can tell its owner what to do.
    if (err instanceof Anthropic.APIError && /credit balance/i.test(err.message)) return json({ error: "Claude's credit balance is too low", reason: "credit" }, 402);
    if (err instanceof Anthropic.APIError) return json({ error: err.message }, 502);
    throw err;
  }
}

/** An answer cut off at the token limit isn't whole JSON: null (the app says so) instead of a crash. */
function parsed(text?: string): unknown {
  if (!text) return null;
  try { return JSON.parse(text); } catch { return null; }
}

export const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), { status, headers: { "content-type": "application/json" } });
