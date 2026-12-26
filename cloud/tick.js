import { cityAt } from "./city.js";
import { observe, reminders, roster, relation, fresh } from "./rules.js";

export async function tick(env, evaluate, send) {
  const db = env.DB;
  const row = await db
    .prepare("SELECT * FROM control WHERE id=1")
    .bind()
    .first();
  if (row.mode === "paused") return;
  const devices = (await db.prepare("SELECT * FROM devices").bind().all())
    .results;
  const state = JSON.parse(row.state);
  const { alerts, report } = await evaluate(state, devices);
  const saved = await db
    .prepare(
      "UPDATE control SET state=?,report=?,revision=revision+1 WHERE id=1 AND revision=? AND mode=?",
    )
    .bind(JSON.stringify(state), JSON.stringify(report), row.revision, row.mode)
    .run();
  if (saved.meta.changes !== 1 || row.mode !== "live") return;
  for (const device of devices) {
    for (const alert of alerts) {
      if (
        alert.kind === "nearby" &&
        (!device.enabled || !(alert.absence >= device.days * 86400))
      )
        continue;
      await send(device, alert);
    }
  }
}

function reader(env, cfg) {
  async function read(path, body) {
    const response = await fetch(cfg.hub + path, {
      method: body ? "POST" : "GET",
      redirect: "manual",
      signal: AbortSignal.timeout(12000),
      headers: {
        authorization: "Bearer " + env.CIRCLE_READER,
        "content-type": "application/json",
        "user-agent": "Circle/1",
      },
      body: body && JSON.stringify(body),
    });
    if (!response.ok)
      throw Error(`Circle source unavailable (${response.status})`);
    return response.json();
  }
  async function rows(name) {
    const { table, fields } = cfg.bindings[name],
      columns = Object.values(fields);
    let after;
    const result = [];
    for (let i = 0; i < 250; i++) {
      const page = await read("/v1/rows/pull", {
        table,
        columns,
        after,
        limit: 200,
      });
      for (const raw of page.rows) {
        if (!columns.every((k) => Object.hasOwn(raw, k)))
          throw Error("Incomplete projection");
        if (raw[fields.deleted] === null)
          result.push(
            Object.fromEntries(
              Object.entries(fields).map(([k, v]) => [k, raw[v]]),
            ),
          );
      }
      after = page.next_cursor;
      if (after === null) return result;
      if (!after || after !== page.rows.at(-1)?.id)
        throw Error("Invalid row cursor");
    }
    throw Error("Projection exceeds page limit");
  }
  async function stream(name, start, end, cursor, maxPages = 12) {
    const items = [];
    for (let i = 0; i < maxPages; i++) {
      const q = new URLSearchParams({ limit: "20" });
      if (cursor) q.set("cursor", cursor);
      if (start != null) {
        q.set("from", new Date(start * 1000).toISOString());
        q.set("until", new Date(end * 1000).toISOString());
      }
      const page = await read("/v1/streams/" + name + "/records?" + q);
      for (const entry of page.entries)
        items.push(...[JSON.parse(entry.body)].flat());
      if (page.next_cursor === null) return { items, cursor };
      if (!page.next_cursor || cursor === page.next_cursor)
        throw Error("Invalid stream cursor");
      cursor = page.next_cursor;
    }
    throw Error("Stream exceeds page limit");
  }
  return { read, rows, stream };
}

// Only corroborated observations extend a first visit's absence threshold.
async function historical(alert, days, source, env, cfg) {
  const end = alert.start,
    start = end - Math.min(366, days + 2) * 86400;
  const fixes = (await source.stream(cfg.location, start, end, null, 24)).items
    .filter((x) => x.tst >= start && x.tst < end)
    .sort((a, b) => b.tst - a.tst);
  let first;
  for (const fix of fixes.slice(0, 20)) {
    const checks = (
      await source.stream(cfg.checks, fix.tst, Math.min(end, fix.tst + 1800))
    ).items
      .filter(
        (x) =>
          x.source === "findmy_ax" &&
          x.person_id === alert.id &&
          fresh(x) &&
          x.checked_at < end &&
          x.checked_at >= fix.tst &&
          x.checked_at - fix.tst <= 900,
      )
      .sort((a, b) => b.checked_at - a.checked_at);
    if (!checks.length) continue;
    const p = await cityAt(env.ASSETS, fix);
    for (const check of checks) {
      if (
        fixes.filter((x) => x.tst === fix.tst).length !== 1 ||
        fixes.find((x) => x.tst <= check.checked_at) !== fix
      )
        continue;
      const near = relation(check, p);
      if (near === true) return end - check.checked_at;
      if (near === false) first = Math.min(first ?? Infinity, check.checked_at);
    }
  }
  if (fixes.length > 20) return alert.absence;
  return first ? Math.max(alert.absence ?? 0, end - first) : alert.absence;
}

export async function evaluate(env, state, devices, now) {
  const cfg = JSON.parse(env.CIRCLE_CONFIG),
    source = reader(env, cfg);
  const fix = await source.read("/v1/streams/" + cfg.location + "/tail");
  const place = await cityAt(env.ASSETS, fix);
  const report = {
    at: now,
    mapped: !!place,
    checks: null,
    roster: state.roster?.length ?? 0,
  };
  const alerts = [];
  if (!place) return { alerts, report };
  try {
    const page = await source.stream(cfg.checks, now - 1800, now);
    const checks = page.items
      .filter((x) => x.source === "findmy_ax" && x.checked_at <= now)
      .sort(
        (a, b) =>
          a.checked_at - b.checked_at ||
          String(a.source_check_id).localeCompare(String(b.source_check_id)),
      );
    report.checks = checks.length;
    const ids = roster(checks);
    if (ids) {
      state.roster = ids;
      report.roster = ids.length;
    }
    const nearby = observe((state.watch ??= {}), checks, place, now);
    const days = Math.max(
      0,
      ...devices.filter((d) => d.enabled).map((d) => d.days),
    );
    for (const alert of nearby) {
      if (days && alert.needsHistory && alert.absence < days * 86400) {
        try {
          alert.absence = await historical(alert, days, source, env, cfg);
        } catch {
          report.historyUnavailable = true;
        }
      }
      alerts.push(alert);
    }
  } catch {
    report.checks = null;
  }
  const hangoutsDue = now - (state.hangoutCheckedAt ?? 0) >= 1800;
  const arrivalsDue =
    state.roster?.length &&
    fix.tst <= now &&
    now - fix.tst <= 900 &&
    fix.tst > (state.arrivalWatch?.lastFix ?? 0);
  if (!hangoutsDue && !arrivalsDue && !alerts.length) return { alerts, report };
  const rows = { people: await source.rows("people") };
  if (hangoutsDue || arrivalsDue) {
    rows.locations = await source.rows("locations");
    if (hangoutsDue) rows.hangouts = await source.rows("hangouts");
    if (arrivalsDue) {
      try {
        rows.arrivalReminders = await source.rows("arrivalReminders");
      } catch {
        report.arrivalsUnavailable = true;
      }
    }
    alerts.push(...reminders(state, rows, place, fix.tst, now, cfg.zone));
  }
  const names = new Map(rows.people.map((p) => [p.id, p.name]));
  for (const alert of alerts) alert.name = names.get(alert.id) || "Someone";
  report.count = alerts.length;
  return { alerts, report };
}
