# /// script
# requires-python = ">=3.11"
# dependencies = ["pyarrow==27.0.0", "shapely==2.2.0", "pyshp==3.2.0"]
# ///
"""Build Circle's static city tiles from Census places and Overture division_area."""

import argparse
import gzip
import json
import struct
from math import floor
from pathlib import Path

import pyarrow.dataset as ds
import shapefile
import shapely
from shapely.geometry import shape


def records(geometry, name, region, country, town=False):
    if not country or not name or len(country) != 2 or not country.isalpha():
        return
    region = (region or "").removeprefix(country + "-") or None
    fields = {"city": name, "region": region, "countryCode": country}
    if town:
        fields["town"] = True
    place = json.dumps(fields)
    for polygon in shapely.get_parts(geometry):
        if polygon.geom_type != "Polygon" or polygon.is_empty:
            continue
        west, south, east, north = polygon.bounds
        if east - west > 180:
            raise ValueError("Expected antimeridian-split polygons")
        simple = shapely.set_precision(
            polygon.simplify(0.00005), 0.000001, mode="pointwise"
        )
        payload = f"[{place},{shapely.to_geojson(simple)}]".encode()
        if len(payload) > 12_000_000:
            raise ValueError("Polygon exceeds the decode budget")
        body = gzip.compress(payload, compresslevel=2, mtime=0)
        entry = struct.pack("<4dI", west, south, east, north, len(body)) + body
        for x in range(floor(west / 2), floor(east / 2) + 1):
            for y in range(floor(south / 2), floor(north / 2) + 1):
                yield f"{x}_{y}", entry


def places(path):
    if path.suffix == ".zip":
        with shapefile.Reader(str(path)) as reader:
            for item in reader.iterShapeRecords():
                town = "COUSUBFP" in item.record.as_dict()
                if town and (
                    item.record.STUSPS not in {"CT", "MA", "ME", "NH", "RI", "VT"}
                    or item.record.LSAD not in {"43", "25"}
                ):
                    continue
                yield (
                    shape(item.shape),
                    item.record.NAME,
                    item.record.STUSPS,
                    "US",
                    town,
                )
        return
    batches = ds.dataset(path, format="parquet").to_batches(
        columns=["names.primary", "country", "region", "geometry"],
        filter=(ds.field("subtype") == "locality")
        & ds.field("is_land")
        & (ds.field("country") != "US"),
        batch_size=1024,
        batch_readahead=2,
    )
    for batch in batches:
        for row in batch.to_pylist():
            yield (
                shapely.from_wkb(row["geometry"]),
                row["primary"],
                row["region"],
                row["country"],
            )


def build(files, output):
    output.mkdir(parents=True, exist_ok=False)
    for path in files:
        print(path.name, flush=True)
        for place in places(path):
            for tile, entry in records(*place):
                with (output / (tile + ".bin")).open("ab") as f:
                    f.write(entry)
                    if f.tell() > 20_000_000:
                        raise ValueError(f"Tile {tile} exceeds the asset budget")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("files", type=Path, nargs="+")
    args = parser.parse_args()
    build(args.files, args.output)
