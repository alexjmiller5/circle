import { test, expect } from "bun:test";
import { Database } from "bun:sqlite";
import { readFileSync } from "node:fs";
export function database() {
  const db = new Database(":memory:");
  const schema = readFileSync(new URL("./schema.sql", import.meta.url), "utf8");
  db.exec(schema);
  db.exec(schema);
  return db;
}
test("bootstrap is repeatable and delivery starts off", () => {
  const db = database();
  expect(db.query("select mode from control").get().mode).toBe("shadow");
  expect(db.query("select * from devices").all()).toEqual([]);
});
export function binding(db) {
  return {
    prepare(sql) {
      return {
        bind(...args) {
          return {
            first: () => db.query(sql).get(...args),
            run: () => ({ meta: db.query(sql).run(...args) }),
            all: () => ({ results: db.query(sql).all(...args) }),
          };
        },
      };
    },
    batch(statements) {
      return db.transaction(() => statements.map((s) => s.run()))();
    },
  };
}
test("one-time credentials expire, cannot replay or impersonate, and preserve preferences", async () => {
  const { default: worker, digest } = await import("./worker.js");
  const db = database(),
    env = { DB: binding(db) };
  const code = "a".repeat(64),
    token = "b".repeat(64);
  const call = (path, secret, body = { token, environment: "production" }) =>
    worker.fetch(
      new Request("https://example.org/" + path, {
        method: "POST",
        headers: { Authorization: "Bearer " + secret },
        body: JSON.stringify(body),
      }),
      env,
    );
  const invite = async (exp) =>
    db.run("insert or replace into invites values(?,?)", [
      await digest(code),
      exp,
    ]);
  await invite(1);
  expect((await call("enroll", code)).status).toBe(403);
  await invite(2e9);
  expect((await call("enroll", code, { token: "bad" })).status).toBe(400);
  const res = await call("enroll", code, {
    token,
    environment: "production",
    nearbyAlerts: { enabled: false, minimumDays: 14 },
  });
  expect(res.status).toBe(200);
  const { credential } = await res.json();
  expect((await call("enroll", code)).status).toBe(403);
  expect((await call("devices", code)).status).toBe(403);
  expect((await call("devices", credential)).status).toBe(204);
  expect(db.query("select hash,enabled,days from devices").get()).toEqual({
    hash: await digest(credential),
    enabled: 0,
    days: 14,
  });
  expect(
    (
      await call("devices", credential, {
        token,
        environment: "production",
        nearbyAlerts: { enabled: true, minimumDays: 0 },
      })
    ).status,
  ).toBe(400);
});

test("shadow evaluation persists without sending and concurrent evaluations cannot both send", async () => {
  const { tick } = await import("./tick.js");
  const db = database(),
    env = { DB: binding(db) };
  db.run("insert into devices values('x','abc','production',1,7,1)");
  const sent = [];
  const evaluate = async (state) => {
    state.visits = 1;
    return {
      alerts: [{ kind: "nearby", id: "p", name: "Sample", absence: 30 * 86400 }],
      report: { mapped: true },
    };
  };
  const send = async () => sent.push(1);
  await tick(env, evaluate, send);
  expect(sent).toHaveLength(0);
  expect(
    JSON.parse(db.query("select state from control").get().state).visits,
  ).toBe(1);
  db.run("update control set mode='live'");
  await Promise.all([tick(env, evaluate, send), tick(env, evaluate, send)]);
  expect(sent).toHaveLength(1);
  db.run("update control set mode='paused'");
  await tick(env, evaluate, send);
  expect(sent).toHaveLength(1);
});
test("a test request is claimed once and never enables normal delivery", async () => {
  const { scheduled } = await import("./worker.js");
  const db = database(),
    env = { DB: binding(db), APNS: "test" };
  db.run("insert into devices values('x','aa','production',1,7,1)");
  db.run("update control set test_device='x'");
  const sent = [];
  const run = () =>
    scheduled(
      env,
      async (d, a) => {
        sent.push(a.kind);
        return 200;
      },
      async () => ({ alerts: [], report: {} }),
    );
  await Promise.all([run(), run()]);
  expect(sent).toEqual(["test"]);
  expect(db.query("select mode from control").get().mode).toBe("shadow");
});
