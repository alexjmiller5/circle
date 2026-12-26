#!/usr/bin/env bash
# Public inputs only. Never write location fixes or credentials into assets.
set -euo pipefail
: "${RUNNER_TEMP:?Set RUNNER_TEMP to a scratch directory}"
src=$(mktemp -d "$RUNNER_TEMP/circle-map.XXXXXXXX")
base=https://overturemaps-us-west-2.s3.us-west-2.amazonaws.com
release=${OVERTURE_RELEASE:-2026-12-16.0}
for type in place cousub; do
  curl --retry 3 -fsSL "https://www2.census.gov/geo/tiger/GENZ2024/shp/cb_2024_us_${type}_500k.zip" -o "$src/$type.zip"
done
curl --retry 3 -fsSL "$base/?list-type=2&prefix=release/$release/theme=divisions/type=division_area/" > "$src/list.xml"
python3 - "$src/list.xml" "$base" <<'PY' > "$src/urls"
import sys
import xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1])
keys = [k.text for k in root.findall(".//{*}Key") if k.text.endswith(".parquet")]
if not keys or root.findtext("{*}IsTruncated") != "false":
    raise SystemExit("Incomplete Overture release")
for key in keys:
    print(sys.argv[2]+"/"+key)
PY
(cd "$src" && xargs -P 4 -n 1 curl -fsSL --retry 3 -O < urls)
uv run scripts/city_tiles.py "$RUNNER_TEMP/assets/cities" "$src/place.zip" "$src/cousub.zip" "$src"/*.parquet
