#!/usr/bin/env python3
"""Rebuild the bundled data files from GeoNames and Natural Earth downloads.

Usage:
    python3 tools/build_data.py <raw-dir> <out-dir> [cities regions globe sky]

With no parts named, everything is rebuilt.

<raw-dir> must contain:
    cities500.txt                     https://download.geonames.org/export/dump/cities500.zip
    countryInfo.txt                   https://download.geonames.org/export/dump/countryInfo.txt
    admin1CodesASCII.txt              https://download.geonames.org/export/dump/admin1CodesASCII.txt
    ne_110m_land.geojson              https://github.com/nvkelso/natural-earth-vector (geojson/)
    ne_110m_lakes.geojson
    ne_110m_admin_0_boundary_lines_land.geojson
    ne_110m_admin_0_countries.geojson
    stars.6.json                      https://github.com/ofrohn/d3-celestial (data/)
    constellations.json
    constellations.lines.json
    starnames.json

Writes to <out-dir>:
    cities.tsv    every place, sorted by population (largest first)
    top.tsv       the prefix of cities.tsv with population >= 100,000
    regions.json  {"countries": {cc: name}, "regions": {"cc.admin1": name}}
    globe.json    {"land": [...], "lakes": [...], "borders": [...], "labels": [...]}
    sky.json      {"stars": [[ra, dec, magnitude, colour]], "lines": [[[ra, dec], ...]],
                   "constellations": [[name, ra, dec]], "names": [[name, ra, dec]]}

City rows are: name, lat, lon, population, country code, admin1 code.
Coordinates are rounded to 2 decimals (about 1 km).
"""
import json
import os
import sys

EXCLUDED_FEATURE_CODES = {"PPLX", "PPLH", "PPLQ", "PPLW", "PPLCH"}
TOP_CUTOFF = 100_000


def build_cities(raw, out):
    rows = []
    with open(os.path.join(raw, "cities500.txt"), encoding="utf-8") as f:
        for line in f:
            c = line.rstrip("\n").split("\t")
            if len(c) < 15 or c[7] in EXCLUDED_FEATURE_CODES:
                continue
            name = c[1].replace("\t", " ").strip()
            if not name:
                continue
            pop = int(c[14] or 0)
            rows.append((pop, name, round(float(c[4]), 2), round(float(c[5]), 2), c[8], c[10]))
    # Largest first; ties broken by name so the output is stable.
    rows.sort(key=lambda r: (-r[0], r[1]))

    def fmt(r):
        pop, name, lat, lon, cc, a1 = r
        return f"{name}\t{lat:g}\t{lon:g}\t{pop}\t{cc}\t{a1}\n"

    with open(os.path.join(out, "cities.tsv"), "w", encoding="utf-8") as f:
        f.writelines(fmt(r) for r in rows)
    top = [r for r in rows if r[0] >= TOP_CUTOFF]
    with open(os.path.join(out, "top.tsv"), "w", encoding="utf-8") as f:
        f.writelines(fmt(r) for r in top)
    print(f"cities: {len(rows):,} places, {len(top):,} over {TOP_CUTOFF:,}")


def build_regions(raw, out):
    countries, regions = {}, {}
    with open(os.path.join(raw, "countryInfo.txt"), encoding="utf-8") as f:
        for line in f:
            if line.startswith("#"):
                continue
            c = line.rstrip("\n").split("\t")
            if len(c) > 4:
                countries[c[0]] = c[4]
    with open(os.path.join(raw, "admin1CodesASCII.txt"), encoding="utf-8") as f:
        for line in f:
            c = line.rstrip("\n").split("\t")
            if len(c) > 1:
                regions[c[0]] = c[1]
    with open(os.path.join(out, "regions.json"), "w", encoding="utf-8") as f:
        json.dump({"countries": countries, "regions": regions}, f, ensure_ascii=False, separators=(",", ":"))
    print(f"regions: {len(countries)} countries, {len(regions)} regions")


def ring(coords):
    out = []
    for lon, lat in coords:
        p = [round(lon, 2), round(lat, 2)]
        if not out or out[-1] != p:
            out.append(p)
    if len(out) > 1 and out[0] == out[-1]:
        out.pop()
    return out


def polygons(path):
    """Outer rings of every polygon (110m land and lakes have no meaningful holes)."""
    with open(path, encoding="utf-8") as f:
        gj = json.load(f)
    result = []
    for feat in gj["features"]:
        g = feat["geometry"]
        polys = [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]
        for poly in polys:
            r = ring(poly[0])
            if len(r) >= 3:
                result.append(r)
    return result


def lines(path):
    with open(path, encoding="utf-8") as f:
        gj = json.load(f)
    result = []
    for feat in gj["features"]:
        g = feat["geometry"]
        parts = [g["coordinates"]] if g["type"] == "LineString" else g["coordinates"]
        for part in parts:
            r = [[round(lon, 2), round(lat, 2)] for lon, lat in part]
            if len(r) >= 2:
                result.append(r)
    return result


def build_globe(raw, out):
    land = polygons(os.path.join(raw, "ne_110m_land.geojson"))
    lakes = polygons(os.path.join(raw, "ne_110m_lakes.geojson"))
    borders = lines(os.path.join(raw, "ne_110m_admin_0_boundary_lines_land.geojson"))
    labels = []
    with open(os.path.join(raw, "ne_110m_admin_0_countries.geojson"), encoding="utf-8") as f:
        for feat in json.load(f)["features"]:
            p = feat["properties"]
            name = p.get("NAME") or p.get("ADMIN")
            if name and p.get("LABEL_X") is not None:
                labels.append([name, round(p["LABEL_X"], 2), round(p["LABEL_Y"], 2), p.get("LABELRANK", 5)])
    with open(os.path.join(out, "globe.json"), "w", encoding="utf-8") as f:
        json.dump({"land": land, "lakes": lakes, "borders": borders, "labels": labels}, f, separators=(",", ":"))
    print(f"globe: {len(land)} land, {len(lakes)} lakes, {len(borders)} borders, {len(labels)} labels")


STAR_LIMIT = 5.0    # magnitude: what a dark suburb shows, about 1,600 stars
NAMED_LIMIT = 1.6   # the couple of dozen stars bright enough to be worth naming


def build_sky(raw, out):
    """Stars, constellation figures and names from d3-celestial. Angles are degrees for the equinox of 2000."""
    def load(name):
        with open(os.path.join(raw, name), encoding="utf-8") as f:
            return json.load(f)

    def point(c):
        return [round(c[0] % 360, 3), round(c[1], 3)]

    names = load("starnames.json")
    stars, named = [], []
    for feat in load("stars.6.json")["features"]:
        p = feat["properties"]
        if p["mag"] > STAR_LIMIT:
            continue
        ra, dec = point(feat["geometry"]["coordinates"])
        try:
            colour = round(float(p.get("bv") or 0.6), 2)   # B-V; 0.6 is a white star like the Sun
        except ValueError:
            colour = 0.6
        stars.append([ra, dec, p["mag"], colour])
        name = names.get(str(feat["id"]), {}).get("name", "")
        if name and p["mag"] <= NAMED_LIMIT:
            named.append((p["mag"], [name, ra, dec]))
    stars.sort(key=lambda s: s[2])
    named.sort(key=lambda n: n[0])

    lines = []
    for feat in load("constellations.lines.json")["features"]:
        for part in feat["geometry"]["coordinates"]:
            if len(part) >= 2:
                lines.append([point(c) for c in part])
    constellations = [[f["properties"]["name"]] + point(f["geometry"]["coordinates"])
                      for f in load("constellations.json")["features"]]
    with open(os.path.join(out, "sky.json"), "w", encoding="utf-8") as f:
        json.dump({"stars": stars, "lines": lines, "constellations": constellations, "names": [n for _, n in named]},
                  f, ensure_ascii=False, separators=(",", ":"))
    print(f"sky: {len(stars):,} stars, {len(lines)} lines, {len(constellations)} constellations, {len(named)} named stars")


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    raw, out = sys.argv[1], sys.argv[2]
    parts = {"cities": build_cities, "regions": build_regions, "globe": build_globe, "sky": build_sky}
    wanted = sys.argv[3:] or list(parts)
    if any(w not in parts for w in wanted):
        sys.exit(__doc__)
    os.makedirs(out, exist_ok=True)
    for w in wanted:
        parts[w](raw, out)


if __name__ == "__main__":
    main()
