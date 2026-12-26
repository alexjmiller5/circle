const key = (s) =>
  typeof s === "string"
    ? s.trim().normalize("NFD").replace(/\p{M}/gu, "").toLowerCase() || null
    : null;
const countryMatches = (s, p) =>
  !key(s) || [key(p.country), key(p.countryCode)].includes(key(s));
export function relation(c, p) {
  if (!key(c.city) || !key(p?.city)) return null;
  return (
    [key(p.city), key(p.district)].includes(key(c.city)) &&
    (!key(c.region) || !key(p.region) || key(c.region) === key(p.region)) &&
    countryMatches(c.country, p)
  );
}
export function roster(checks) {
  let result = null,
    group = [];
  for (const c of checks) {
    if (group.length && c.checked_at - group[0].checked_at > 90) group = [];
    group.push(c);
    if (
      group.length === c.run_rows &&
      group.every(
        (x) =>
          x.run_complete === true &&
          x.run_unresolved === 0 &&
          x.run_rows === group.length &&
          x.person_id &&
          x.source === "findmy_ax",
      )
    ) {
      const ids = new Set(group.map((x) => x.person_id));
      if (ids.size === group.length) result = [...ids];
    }
  }
  return result;
}
export function fresh(c) {
  return (
    c.paused === false &&
    Number.isFinite(c.age_seconds) &&
    c.age_seconds >= 0 &&
    c.age_seconds <= 600
  );
}
export function observe(visits, checks, place, now) {
  const alerts = [];
  for (const c of checks) {
    const id = c.person_id,
      t = c.checked_at,
      cid = c.source_check_id;
    if (
      !id ||
      Object.hasOwn(Object.prototype, id) ||
      !cid ||
      !Number.isFinite(t) ||
      t > now ||
      c.source !== "findmy_ax"
    )
      continue;
    const v = (visits[id] ??= { confirmedInside: false });
    if (
      t < v.latestCheckedAt ||
      cid === v.latestCheckID ||
      cid === v.candidate?.checkID
    )
      continue;
    if (t === v.latestCheckedAt) {
      delete v.candidate;
      continue;
    }
    v.latestCheckedAt = t;
    v.latestCheckID = cid;
    const nearby = relation(c, place);
    if (nearby === null || !fresh(c) || now - t > 900) {
      delete v.candidate;
      continue;
    }
    if (!nearby) v.firstAwayAt ??= t;
    if (nearby === v.confirmedInside) {
      if (nearby) v.lastSeenAt = t;
      delete v.candidate;
      continue;
    }
    if (v.candidate?.nearby !== nearby) {
      v.candidate = { nearby, checkedAt: t, checkID: cid };
      continue;
    }
    const start = v.candidate.checkedAt;
    if (t - start < 300) continue;
    v.confirmedInside = nearby;
    delete v.candidate;
    if (nearby) {
      const previous = v.lastSeenAt ?? v.firstAwayAt;
      alerts.push({
        id,
        kind: "nearby",
        start,
        needsHistory: v.lastSeenAt == null,
        absence: previous == null ? null : start - previous,
      });
      v.lastSeenAt = t;
    }
  }
  return alerts;
}
function localTime(seconds, zone) {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: zone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
    hourCycle: "h23",
  }).formatToParts(seconds * 1000);
  const o = Object.fromEntries(parts.map((p) => [p.type, p.value]));
  return Date.UTC(+o.year, o.month - 1, +o.day, +o.hour, +o.minute, +o.second);
}
function due(last, cadence, now) {
  if (last == null) return true;
  const d = new Date(last);
  if (cadence === "weekly" || cadence === "fortnightly")
    d.setUTCDate(d.getUTCDate() + (cadence === "weekly" ? 7 : 14));
  else {
    const day = d.getUTCDate();
    d.setUTCMonth(d.getUTCMonth() + (cadence === "monthly" ? 1 : 3), 1);
    d.setUTCDate(
      Math.min(
        day,
        new Date(
          Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0),
        ).getUTCDate(),
      ),
    );
  }
  return +d <= now;
}
export function reminders(state, rows, p, at, now, zone) {
  const output = [];
  if (!key(p?.city)) return output;
  const bases = Object.groupBy(
    rows.locations.filter((l) => !l.end),
    (l) => l.person,
  );
  const match = (l) =>
    key(l?.city) &&
    [key(p.city), key(p.district)].includes(key(l.city.split(",")[0])) &&
    countryMatches(l?.country, p);
  const people = new Map(rows.people.map((x) => [x.id, x]));
  const local = localTime(now, zone),
    hour = new Date(local).getUTCHours();
  if (rows.hangouts && now - (state.hangoutCheckedAt ?? 0) >= 1800) {
    state.hangoutCheckedAt = now;
    state.reminded ??= {};
    if (hour >= 10 && hour < 20) {
      const last = new Map();
      for (const h of rows.hangouts) {
        const day = Date.parse(h.date + "T12:00:00Z");
        if (!(day <= local)) continue;
        for (const id of typeof h.people === "string"
          ? JSON.parse(h.people)
          : h.people)
          last.set(id, Math.max(day, last.get(id) ?? 0));
      }
      for (const { id, hangoutCadence: c } of rows.people) {
        if (
          !["weekly", "fortnightly", "monthly", "quarterly"].includes(c) ||
          bases[id]?.length !== 1 ||
          !match(bases[id][0])
        )
          continue;
        if (
          state.reminded[id] &&
          !due(localTime(state.reminded[id], zone), c, local)
        )
          continue;
        if (!due(last.get(id), c, local)) continue;
        output.push({ kind: "hangout", id });
        state.reminded[id] = now;
      }
    }
  }
  if (
    !state.roster?.length ||
    !rows.arrivalReminders ||
    !Number.isFinite(at) ||
    at > now ||
    now - at > 900 ||
    !key(p.countryCode)
  )
    return output;
  const a = (state.arrivalWatch ??= {});
  if (at <= a.lastFix) return output;
  a.lastFix = at;
  const city = {
    name: key(p.city),
    country: key(p.countryCode),
    region: key(p.region),
  };
  const same = (x) =>
    x?.name === city.name &&
    x.country === city.country &&
    (x.region ?? null) === city.region;
  if (same(a.confirmed)) {
    delete a.pending;
    return output;
  }
  if (!same(a.pending?.city) || at - a.pending.at > 900) {
    a.pending = { city, at };
    return output;
  }
  if (at - a.pending.at < 300) return output;
  a.confirmed = city;
  delete a.pending;
  for (const [id, choices] of Object.entries(
    Object.groupBy(rows.arrivalReminders, (x) => x.person),
  )) {
    if (!people.has(id) || state.roster.includes(id) || choices.length !== 1)
      continue;
    const r = choices[0];
    if (
      match(
        r.city
          ? r
          : !r.country && bases[id]?.length === 1
            ? bases[id][0]
            : null,
      )
    )
      output.push({ kind: "arrival", id });
  }
  return output;
}
