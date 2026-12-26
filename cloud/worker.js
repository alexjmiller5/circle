import { tick, evaluate } from "./tick.js";
import { push } from "./apns.js";
const hex = (bytes) =>
  Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
export async function digest(text) {
  return hex(
    new Uint8Array(
      await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)),
    ),
  );
}
const empty = (status) => new Response(null, { status });
async function register(request, { DB }) {
  const path = new URL(request.url).pathname;
  if (path === "/health" && request.method === "GET") return empty(204);
  if (!["/enroll", "/devices"].includes(path) || request.method !== "POST")
    return empty(404);
  const secret = /^Bearer ([a-f0-9]{64})$/.exec(
    request.headers.get("Authorization") || "",
  )?.[1];
  if (!secret) return empty(403);
  if (Number(request.headers.get("content-length")) > 4096) return empty(413);
  const reader = request.body?.getReader();
  if (!reader) return empty(400);
  let body = "";
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    if (body.length + value.length > 4096) return empty(413);
    body += new TextDecoder().decode(value);
  }
  let input;
  try {
    input = JSON.parse(body);
  } catch {
    return empty(400);
  }
  const { token, environment, nearbyAlerts: p } = input ?? {};
  if (
    typeof token !== "string" ||
    !/^(?:[0-9a-f]{2}){16,100}$/.test(token) ||
    !["production", "development"].includes(environment) ||
    (p !== undefined &&
      (typeof p?.enabled !== "boolean" ||
        !Number.isInteger(p.minimumDays) ||
        p.minimumDays < 1 ||
        p.minimumDays > 365))
  )
    return empty(400);
  const now = Math.floor(Date.now() / 1000),
    hash = await digest(secret);
  const enabled = p ? Number(p.enabled) : null,
    days = p?.minimumDays ?? null;
  if (path === "/devices") {
    const result = await DB.prepare(
      "UPDATE devices SET token=?,environment=?,enabled=coalesce(?,enabled),days=coalesce(?,days),updated=? WHERE hash=?",
    )
      .bind(token, environment, enabled, days, now, hash)
      .run();
    return empty(result.meta.changes === 1 ? 204 : 403);
  }
  const credential = hex(crypto.getRandomValues(new Uint8Array(32)));
  const [result] = await DB.batch([
    DB.prepare(
      `INSERT INTO devices(hash,token,environment,enabled,days,updated)
   SELECT ?,?,?,coalesce(?,1),coalesce(?,7),? FROM invites WHERE hash=? AND expires>?
   ON CONFLICT(token) DO UPDATE SET hash=excluded.hash,environment=excluded.environment,
   enabled=coalesce(?,devices.enabled),days=coalesce(?,devices.days),updated=excluded.updated`,
    ).bind(
      await digest(credential),
      token,
      environment,
      enabled,
      days,
      now,
      hash,
      now,
      enabled,
      days,
    ),
    DB.prepare("DELETE FROM invites WHERE hash=? OR expires<=?").bind(
      hash,
      now,
    ),
  ]);
  return result.meta.changes === 1
    ? Response.json(
        { credential },
        { headers: { "Cache-Control": "no-store" } },
      )
    : empty(403);
}
export async function scheduled(
  env,
  send = (d, a) => push(env, d, a),
  run = (s, d) => evaluate(env, s, d, Math.floor(Date.now() / 1000)),
) {
  const db = env.DB;
  const row = await db
    .prepare("SELECT test_device,mode FROM control WHERE id=1")
    .bind()
    .first();
  if (row.mode === "live" && !env.APNS)
    throw Error("Live mode requires push credentials");
  if (row.test_device && env.APNS && row.mode === "shadow") {
    const claimed = await db
      .prepare(
        "UPDATE control SET test_device=NULL WHERE id=1 AND mode='shadow' AND test_device=?",
      )
      .bind(row.test_device)
      .run();
    if (claimed.meta.changes === 1) {
      const device = await db
        .prepare("SELECT * FROM devices WHERE hash=?")
        .bind(row.test_device)
        .first();
      if (device) {
        const status = await send(device, { kind: "test" });
        await db
          .prepare("INSERT INTO test_results(at,status) VALUES(?,?)")
          .bind(Math.floor(Date.now() / 1000), status)
          .run();
      }
    }
  }
  await tick(env, run, async (device, alert) => {
    const status = await send(device, alert);
    if (status === 410)
      await db
        .prepare("DELETE FROM devices WHERE hash=? AND token=?")
        .bind(device.hash, device.token)
        .run();
    else if (status !== 200) console.warn("APNs status", status);
  });
}
export default {
  async scheduled(event, env) {
    await scheduled(env);
  },
  async fetch(request, env) {
    try {
      return await register(request, env);
    } catch {
      return empty(503);
    }
  },
};
