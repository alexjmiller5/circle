import gzip
import json
import struct

from shapely.geometry import MultiPolygon, box

from scripts.city_tiles import records


def test_islands_and_negative_tile_edges():
    geometry = MultiPolygon([box(-2.1, 1, -1.9, 1.1), box(4.1, 3, 4.2, 3.1)])
    tiles = dict(records(geometry, "Sample", "US-TX", "US"))
    assert set(tiles) == {"-2_0", "-1_0", "2_1"}
    entry = tiles["2_1"]
    assert struct.unpack_from("<4dI", entry) == (4.1, 3, 4.2, 3.1, len(entry) - 36)
    place, shape = json.loads(gzip.decompress(entry[36:]))
    assert place == {"city": "Sample", "region": "TX", "countryCode": "US"}
    rings = shape["coordinates"]
    assert len(rings) == 1
    assert rings[0][0] == rings[0][-1]


def test_worker_reads_compiled_tile(tmp_path):
    import subprocess
    from pathlib import Path

    import pyarrow as pa
    import pyarrow.parquet as pq

    from scripts.city_tiles import build

    source = tmp_path / "sample.parquet"
    areas = [
        {
            "names": {"primary": "Sample"},
            "region": "CA-ON",
            "country": "CA",
            "geometry": box(-80, 42, -79, 43).wkb,
            "subtype": kind,
            "is_land": True,
        }
        for kind in ("locality", "county")
    ]
    pq.write_table(pa.Table.from_pylist(areas), source)
    build([source], tmp_path / "cities")
    program = """
      import {cityAt} from './cloud/city.js';
      const assets = {fetch: url => new Response(Bun.file(process.argv[1] + new URL(url).pathname))};
      console.log(JSON.stringify(await cityAt(assets,{lat:42.5,lon:-79.5,acc:20})));
    """
    result = subprocess.check_output(
        ["bun", "-e", program, str(tmp_path)], cwd=Path(__file__).resolve().parents[1]
    )
    assert json.loads(result) == {
        "city": "Sample",
        "region": "ON",
        "countryCode": "CA",
        "country": "Canada",
    }
