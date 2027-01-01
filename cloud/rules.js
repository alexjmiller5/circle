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
