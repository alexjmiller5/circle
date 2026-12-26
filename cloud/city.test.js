import { expect, test } from "bun:test";
import { cityAt } from "./city.js";

const box = (a, b) => [
  [a, a],
  [a, b],
  [b, b],
  [b, a],
  [a, a],
];
const city = { city: "Sample", region: "TX", countryCode: "US" };
const area = [city, [box(-2, 0), box(-1.5, -1)]];
function tiles(records) {
  return {
    fetch: async (url) => {
      expect(new URL(url).pathname).toBe("/cities/-1_-1.bin");
      return new Response(
        Buffer.concat(
          records.map(([place, coordinates]) => {
            const body = Bun.gzipSync(JSON.stringify([place, { coordinates }]));
            const header = Buffer.alloc(36);
            [-2, -2, 0, 0].forEach((n, i) => header.writeDoubleLE(n, i * 8));
            header.writeUInt32LE(body.length, 32);
            return Buffer.concat([header, body]);
          }),
        ),
      );
    },
  };
}
test("reads only the matching tile, preserves location fields and excludes holes", async () => {
  const assets = tiles([area]);
  expect(await cityAt(assets, { lat: -0.4, lon: -1.2 })).toEqual({
    ...city,
    country: "United States",
  });
  expect(await cityAt(assets, { lat: -1.2, lon: -1.2 })).toBeNull();
});
test("no guesses on boundaries, overlaps or absent coverage", async () => {
  for (const lon of [-1, -1.00001, -1.5]) {
    expect(await cityAt(tiles([area]), { lat: -1.2, lon })).toBeNull();
  }
  const fix = { lat: -0.3, lon: -0.4 };
  expect(
    await cityAt(
      tiles([area, [{ ...city, city: "Other" }, [box(-1, 0)]]]),
      fix,
    ),
  ).toBeNull();
  expect(await cityAt(tiles([]), fix)).toBeNull();
  expect(
    await cityAt({ fetch: () => new Response(null, { status: 404 }) }, fix),
  ).toBeNull();
});
test("rejects invalid coordinates before requesting assets", async () => {
  for (const lat of [null, NaN, Infinity, 91, "0", undefined]) {
    expect(await cityAt(null, { lat, lon: 0 })).toBeNull();
  }
  expect(await cityAt(null, { lon: 181, lat: 0 })).toBeNull();
});
test("a fix with uncertainty reaching the border cannot establish a city", async () => {
  expect(
    await cityAt(tiles([area]), { lat: -1.2, lon: -0.999, acc: 200 }),
  ).toBeNull();
});

test("broken tiles and service errors are distinguishable from an unmapped city", async () => {
  const fix = { lat: 40, lon: -75 };
  for (const response of [
    new Response(new Uint8Array(36)),
    new Response(null, { status: 503 }),
  ]) {
    await expect(cityAt({ fetch: () => response }, fix)).rejects.toThrow();
  }
});

test("a New England town contains a named district without creating two cities", async () => {
  const town = [{ ...city, city: "Town", town: true }, [box(-2, 0)]];
  const fix = { lat: -0.4, lon: -1.2 };
  for (const records of [
    [area, town],
    [town, area],
  ]) {
    expect(await cityAt(tiles(records), fix)).toEqual({
      ...city,
      city: "Town",
      district: "Sample",
      country: "United States",
    });
  }
});
