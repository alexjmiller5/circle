import { test, expect } from "bun:test";
import { observe, relation } from "./rules.js";
import { evaluate } from "./tick.js";
const place = {
  city: "Example",
  country: "Canada",
  countryCode: "CA",
  region: "ON",
};
const check = (t, city = "Example", id = "p") => ({
  city,
  person_id: id,
  checked_at: t,
  source_check_id: String(t) + id,
  source: "findmy_ax",
  age_seconds: 5,
  paused: false,
  run_complete: true,
  run_unresolved: 0,
  run_rows: 2,
});
test("fresh, distinct observations confirm a visit once and measure absence at first entry", () => {
  const state = {};
  expect(observe(state, [check(1, "Elsewhere")], place, 5)).toEqual([]);
  expect(observe(state, [check(700000), check(700200)], place, 700210)).toEqual(
    [],
  );
  expect(observe(state, [check(700300)], place, 700305)[0].absence).toBe(
    699999,
  );
  expect(observe(state, [check(700300), check(700600)], place, 700610)).toEqual(
    [],
  );
  expect(relation({ ...check(1), country: "US" }, place)).toBe(false);
  expect(relation(check(1), null)).toBeNull();
});
test("stale and paused evidence cannot rearm a visit", () => {
  const state = {};
  observe(state, [check(10), check(310)], place, 320);
  observe(
    state,
    [check(500, "Elsewhere"), { ...check(900, "Elsewhere"), paused: true }],
    place,
    910,
  );
  expect(observe(state, [check(1000), check(1300)], place, 1310)).toEqual([]);
  expect(state.p.confirmedInside).toBe(true);
});
test("a config with unused bindings and a saved state with unused keys still evaluate, reading only people", async () => {
  const shape = [
    [
      [-2, -2],
      [-2, 0],
      [0, 0],
      [0, -2],
      [-2, -2],
    ],
  ];
  const body = Bun.gzipSync(
    JSON.stringify([
      { city: "Example", region: "ON", countryCode: "CA" },
      { coordinates: shape },
    ]),
  );
  const header = Buffer.alloc(36);
  [-2, -2, 0, 0].forEach((n, i) => header.writeDoubleLE(n, i * 8));
  header.writeUInt32LE(body.length, 32);
  const table = (name, fields) => ({
    table: name,
    fields: Object.fromEntries(fields.map((f) => [f, f])),
  });
  const env = {
    ASSETS: { fetch: async () => new Response(Buffer.concat([header, body])) },
    CIRCLE_CONFIG: JSON.stringify({
      hub: "https://example.invalid",
      checks: "checks",
      location: "location",
      zone: "UTC",
      bindings: {
        people: table("people", ["id", "name", "deleted", "hangoutCadence"]),
        locations: table("bases", ["id", "person", "city", "end", "deleted"]),
        hangouts: table("hangouts", ["id", "date", "people", "deleted"]),
        arrivalReminders: table("arrivals", ["id", "person", "deleted"]),
      },
    }),
  };
  const now = 2000000000,
    tables = [];
  const state = {
    roster: ["p"],
    hangoutCheckedAt: 1,
    reminded: { p: 1 },
    arrivalWatch: { lastFix: 1, confirmed: { name: "example", country: "ca" } },
    watch: { p: { confirmedInside: false, firstAwayAt: now - 40 * 86400 } },
  };
  const previous = globalThis.fetch;
  try {
    globalThis.fetch = async (url, options) => {
      const path = new URL(url).pathname;
      if (path.endsWith("/tail"))
        return Response.json({ lat: -1, lon: -1, tst: now - 10 });
      if (path.endsWith("/records"))
        return Response.json({
          entries: [now - 400, now - 20].map((t) => ({
            body: JSON.stringify(check(t)),
          })),
          next_cursor: null,
        });
      const request = JSON.parse(options.body);
      tables.push(request.table);
      expect(request.columns).toContain("hangoutCadence");
      return Response.json({
        rows: [
          { id: "p", name: "Sample", deleted: null, hangoutCadence: "weekly" },
        ],
        next_cursor: null,
      });
    };
    const { alerts, report } = await evaluate(
      env,
      state,
      [{ enabled: 1, days: 7 }],
      now,
    );
    expect(alerts.map((a) => [a.kind, a.id, a.name])).toEqual([
      ["nearby", "p", "Sample"],
    ]);
    expect(report.count).toBe(1);
    expect(tables).toEqual(["people"]);
    expect(state.watch.p.confirmedInside).toBe(true);
  } finally {
    globalThis.fetch = previous;
  }
});

test("the Worker rejects source redirects without forwarding the reader credential", async () => {
  const { evaluate } = await import("./tick.js");
  const previous = globalThis.fetch;
  let calls = 0,
    mode;
  try {
    globalThis.fetch = async (_, options) => {
      calls++;
      mode = options.redirect;
      return Response.redirect("https://example.org", 302);
    };
    await expect(
      evaluate(
        {
          CIRCLE_CONFIG: JSON.stringify({
            hub: "https://example.invalid",
            location: "location",
          }),
        },
        {},
        [],
        1,
      ),
    ).rejects.toThrow("Circle source unavailable (302)");
    expect(calls).toBe(1);
    expect(mode).toBe("manual");
  } finally {
    globalThis.fetch = previous;
  }
});

test("Soma requests use the public Worker route", async () => {
  const config = await Bun.file(
    new URL("./wrangler.jsonc", import.meta.url),
  ).json();
  expect(config.compatibility_flags).toContain("global_fetch_strictly_public");
});
