import { test, expect } from "bun:test";
import { observe, roster, reminders, relation } from "./rules.js";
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
test("collector pages have different timestamps, but partial and unresolved runs cannot replace the roster", () => {
  expect(roster([check(1), check(4, "Example", "q")])).toEqual(["p", "q"]);
  expect(roster([check(1), check(601, "Example", "q")])).toBeNull();
  expect(
    roster([check(1), { ...check(4, "Example", "q"), run_unresolved: 1 }]),
  ).toBeNull();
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
test("hangouts survive collector failure and arrivals exclude the last complete roster", () => {
  const t = Date.UTC(2026, 0, 1, 12) / 1000;
  const state = { roster: ["p"] },
    rows = {
      people: ["p", "q"].map((id) => ({
        id,
        name: id,
        hangoutCadence: "weekly",
      })),
      locations: ["p", "q"].map((person) => ({ person, city: "Example" })),
      hangouts: [],
      arrivalReminders: [{ person: "p" }, { person: "q" }],
    };
  const run = (at) => reminders(state, rows, place, at, at, "UTC");
  expect(run(t).map((x) => x.kind)).toEqual(["hangout", "hangout"]);
  expect(run(t + 300)).toEqual([{ kind: "arrival", id: "q" }]);
  expect(run(t + 1900)).toEqual([]);
  expect(run(t + 7 * 86400)).toHaveLength(2);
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
