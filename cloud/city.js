// Coordinates in the tile are [longitude, latitude]. The build simplifies by
// 0.00005 degrees and rounds to six decimals. Exclude that margin plus GPS error.
function contains(rings, x, y, accuracy) {
  const scale = Math.cos((y * Math.PI) / 180);
  const margin = 0.000052 + accuracy / 110000;
  let inside = false;
  for (const ring of rings) {
    for (let i = 1; i < ring.length; i++) {
      const [ax, ay] = ring[i - 1],
        [bx, by] = ring[i];
      if (ay > y !== by > y && x < ax + ((y - ay) * (bx - ax)) / (by - ay)) {
        inside = !inside;
      }
      if (y < Math.min(ay, by) - margin || y > Math.max(ay, by) + margin)
        continue;
      const dx = (bx - ax) * scale,
        dy = by - ay;
      const px = (x - ax) * scale,
        py = y - ay;
      const t = Math.max(
        0,
        Math.min(1, (px * dx + py * dy) / (dx * dx + dy * dy || 1)),
      );
      if (Math.hypot(px - t * dx, py - t * dy) <= margin) return null;
    }
  }
  return inside;
}

const countries = new Intl.DisplayNames(["en"], { type: "region" });

// Worker static asset binding. No network fallback or coordinate logging.
export async function cityAt(assets, { lat, lon, acc = 0 }) {
  if (
    ![lat, lon, acc].every(Number.isFinite) ||
    Math.abs(lat) >= 90 ||
    Math.abs(lon) > 180 ||
    acc < 0
  )
    return null;
  const tile = Math.floor(lon / 2) + "_" + Math.floor(lat / 2);
  const response = await assets.fetch(
    "https://assets.invalid/cities/" + tile + ".bin",
  );
  if (response.status === 404) return null;
  if (!response.ok) throw new Error("Circle boundary tile unavailable");
  // Each entry is four little-endian doubles (W,S,E,N), a uint32 byte
  // count, then one gzipped polygon. Inflate only plausible candidates.
  const buffer = await response.arrayBuffer();
  const view = new DataView(buffer);
  let match = null,
    town = null;
  for (let pos = 0; pos < buffer.byteLength;) {
    const west = view.getFloat64(pos, true),
      south = view.getFloat64(pos + 8, true);
    const east = view.getFloat64(pos + 16, true),
      north = view.getFloat64(pos + 24, true);
    const size = view.getUint32(pos + 32, true);
    pos += 36 + size;
    if (!size || pos > buffer.byteLength)
      throw new Error("Invalid Circle tile");
    if (lon < west || lon > east || lat < south || lat > north) continue;
    const body = new Response(new Uint8Array(buffer, pos - size, size)).body;
    const stream = body.pipeThrough(new DecompressionStream("gzip"));
    const [place, shape] = await new Response(stream).json();
    const hit = contains(shape.coordinates, lon, lat, acc);
    if (hit === null || (hit && (place.town ? town : match))) return null;
    if (hit && place.town) town = place;
    else if (hit) match = place;
  }
  if (town) {
    delete town.town;
    if (
      match &&
      (match.region !== town.region || match.countryCode !== town.countryCode)
    )
      return null;
    if (match && match.city !== town.city) town.district = match.city;
    match = town;
  }
  return match && { ...match, country: countries.of(match.countryCode) };
}
