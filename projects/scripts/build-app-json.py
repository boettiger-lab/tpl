"""Write config/app.json for the TPL Projects explorer.

The TPL project lists for the map (TPL_IDS, WCB_IDS) are written in by this
script from config/tpl-ids.json, which scripts/tpl-ids.sql produces. The SQL
side applies the same rule itself (ALM_SET, WCB_SET), so the two agree.
Run from projects/:  python3 scripts/build-app-json.py
"""
import json, pathlib

here = pathlib.Path(__file__).resolve().parent.parent
ids = json.loads((here / 'config/tpl-ids.json').read_text())

# A record names TPL when, after its bookkeeping mentions are removed (Almanac
# notes such as "overlapped with TPL ID 10432695" or "dissolved by TPL to align
# with the GIS data"), it contains "Trust for Public Land(s)" in any case, with
# or without "the", or the capitalised abbreviation TPL or T.P.L.
CLEAN = r"'(?i)(former\s+)?TPL\s+(unique\s+)?ids?\b|dissolved\s+by\s+TPL|TPL\s+dissolved|TPL\s+website'"
RULE = r"'(?i:trust\s+for\s+(the\s+)?public\s+lands?)|\bT\.?\s?P\.?\s?L\b'"
names_tpl = lambda cols: f"regexp_matches(regexp_replace(concat_ws(' | ', {cols}), {CLEAN}, '', 'g'), {RULE})"
ALM_TPL = ("tpl_id IN (SELECT tpl_id FROM read_parquet('s3://public-tpl/conservation-almanac-2024-funding.parquet') "
           f"WHERE {names_tpl('sponsor, program, data_provider, data_source')} "
           "UNION SELECT tpl_id FROM read_parquet('s3://public-tpl/conservation-almanac-2024-sites.parquet') "
           f"WHERE {names_tpl('owner, manager, easement, comments, site')})")
WCB_TPL = names_tpl('PrimGrante, ProjName, Comment')

ALM_HEX = "read_parquet('s3://public-tpl/conservation-almanac-2024-sites/hex/h0=*/data_0.parquet')"
WCB_HEX = "read_parquet('s3://public-tpl/wcb-approved-projects/hex/h0=*/data_0.parquet')"
TRACT_HEX = "read_parquet('s3://public-census/census-2024/tract/hex/h0=*/data_0.parquet')"
# Project cells of the chosen set: everywhere, or in one state (Almanac by its
# state field; WCB is California only).
ALL_CELLS = (f"SELECT h0, h8, h10 FROM {ALM_HEX} WHERE {{{{ALM_SET}}}} "
             f"UNION ALL SELECT h0, h8, h10 FROM {WCB_HEX} WHERE {{{{WCB_SET}}}}")
STATE_CELLS = (f"SELECT h0, h8, h10 FROM {ALM_HEX} WHERE state_id = '{{{{ID}}}}' AND {{{{ALM_SET}}}} "
               f"UNION ALL SELECT h0, h8, h10 FROM {WCB_HEX} WHERE '{{{{ID}}}}' = 'CA' AND {{{{WCB_SET}}}}")
# A county's tract cells first, then the project cells among them.
COUNTY_TRACTS = f"SELECT DISTINCT h0, h10 FROM {TRACT_HEX} WHERE left(GEOID, 5) = '{{{{ID}}}}'"
COUNTY_CELLS = (f"SELECT DISTINCT p.h0, p.h8, p.h10 FROM ({ALL_CELLS}) p "
                f"SEMI JOIN ({COUNTY_TRACTS}) t ON t.h0 = p.h0 AND t.h10 = p.h10")

YEAR_STOPS = [1940, 1960, 1980, 1990, 2000, 2005, 2010] + list(range(2015, 2026))

csv = lambda xs: ',' + ','.join(str(x) for x in xs) + ','
in_set = lambda prop, token: ["any", ["==", ["to-string", "{{ALL}}"], "1"],
                              ["in", ["concat", ",", ["to-string", ["get", prop]], ","], token]]

app = {
  "id": "tpl-projects",
  "title": "TPL Projects Explorer",
  "mcp_url": "https://tpl.nrp-nautilus.io/api/mcp",
  "project_url": "https://github.com/boettiger-lab/tpl",
  "view": {"center": [-98.5, 39.5], "zoom": 3.6},
  "intro": ("<h2>Trust for Public Land projects</h2>"
            "<p>Click a state on the map, or switch to counties and click one or more, or draw or upload an area. Narrow the projects with the <b>Years</b> slider. "
            "The report summarises the projects in that area (how many, how many acres, what funded them) and then "
            "lists the conservation ballot measures voters decided there, then describes the land under the union of their footprints: climate, biodiversity, carbon, land cover, parks and the communities around it. "
            "Click a project footprint on the map, or open a project from the table, for that project's details.</p>"
            "<p>Projects are Conservation Almanac sites and California Wildlife Conservation Board (WCB) projects. "
            "The <b>Projects</b> setting switches between TPL projects and every project in both sources.</p>"
            "<p class=\"tile-note\"><b>Prototype.</b> The public Almanac has no field that marks a TPL project. Here a TPL project is "
            "a site whose funding records (sponsor, program, data provider or source), owner, manager, easement holder, notes or name name the Trust for Public Land "
            "in any of its spellings, and a WCB project whose grantee, name or notes do. That finds 444 Almanac sites and 25 WCB projects. "
            "Every number comes from fixed SQL; open “Method &amp; SQL” under any panel to read it.</p>"),
  "labels": {"area": "Area", "sections": "Report sections", "place_hint": "Click an area on the map"},
  "controls": {"collapse": "auto"},
  "params": [
    {"id": "set", "label": "Projects", "token": "SET", "default": "tpl", "options": [
      {"value": "tpl", "label": "TPL projects", "tpl_ids": ids["almanac"], "wcb_ids": ids["wcb"],
       "tokens": {"ALM_SET": ALM_TPL, "WCB_SET": WCB_TPL, "ALL": "0",
                  "TPL_IDS": csv(ids["almanac"]), "WCB_IDS": csv(ids["wcb"])}},
      {"value": "all", "label": "All Almanac and WCB projects",
       "tokens": {"ALM_SET": "TRUE", "WCB_SET": "TRUE", "ALL": "1", "TPL_IDS": ",", "WCB_IDS": ","}}]},
    # Year of protection (Almanac) or board approval (WCB), and election year for
    # ballot measures. The full span applies no filter, so projects with no year
    # stay in; app/extensions.js builds the ALM_PICK / WCB_PICK tokens from it.
    {"id": "years", "label": "Years", "token": "YEAR", "control": "range", "options": YEAR_STOPS,
     "default": [YEAR_STOPS[0], YEAR_STOPS[-1]], "all_label": "All years"}
  ],
  "statewide": {
    "label": "United States", "kind_label": "Nationwide",
    "description": "Every project of the chosen set in the United States",
    "aoi": f"SELECT DISTINCT h0, h8 FROM ({ALL_CELLS})",
    "aoi10": f"SELECT DISTINCT h0, h8, h10 FROM ({ALL_CELLS})"
  },
  "area_sources": [{"type": "polygon", "label": "Draw or upload an area",
                    "description": "Draw an area on the map or upload a GeoJSON file, and summarise the projects inside it",
                    "kind_label": "Drawn area", "compare_with": False}],
  "default_mode": "states",
  "overview": "projects",
  "themes": ["ballot", "climate", "biodiversity", "carbon", "landcover", "parks", "equity"],
  "jurisdictions": [
    {"id": "states", "label": "State", "singular": "State",
     "description": "Click a state on the map; the report covers its projects",
     "aoi": f"SELECT DISTINCT h0, h8 FROM ({STATE_CELLS})",
     "aoi10": f"SELECT DISTINCT h0, h8, h10 FROM ({STATE_CELLS})",
     "list": ("SELECT STUSPS AS id, NAME AS name, ST_XMin(geom) AS xmin, ST_YMin(geom) AS ymin, ST_XMax(geom) AS xmax, ST_YMax(geom) AS ymax "
              "FROM read_parquet('s3://public-census/census-2024/state.parquet') WHERE STATEFP < '60' ORDER BY NAME"),
     "boundary": {"url": "https://s3-west.nrp-nautilus.io/public-census/census-2024/state.pmtiles",
                  "source_layer": "state", "id_prop": "STUSPS", "name_prop": "NAME"}},
    {"id": "county", "label": "Counties", "singular": "County", "multiple": True,
     "description": "Click one or more counties on the map; the report covers the projects' land inside them",
     "aoi": f"SELECT DISTINCT h0, h8 FROM ({COUNTY_CELLS})",
     "aoi10": COUNTY_CELLS,
     "list": ("SELECT c.GEOID AS id, c.NAMELSAD || ', ' || s.STUSPS AS name, ST_XMin(c.geom) AS xmin, ST_YMin(c.geom) AS ymin, "
              "ST_XMax(c.geom) AS xmax, ST_YMax(c.geom) AS ymax "
              "FROM read_parquet('s3://public-census/census-2024/county.parquet') c "
              "JOIN read_parquet('s3://public-census/census-2024/state.parquet') s USING (STATEFP) "
              "WHERE c.STATEFP < '60' ORDER BY s.STUSPS, c.NAME"),
     "boundary": {"url": "https://s3-west.nrp-nautilus.io/public-census/census-2024/county.pmtiles",
                  "source_layer": "county", "id_prop": "GEOID", "name_prop": "NAMELSAD"}},
    {"id": "site", "label": "One project", "singular": "Almanac project",
     "description": "One Conservation Almanac site: its details, funding and land",
     "aoi": f"SELECT DISTINCT h0, h8 FROM {ALM_HEX} WHERE tpl_id = {{{{ID}}}}",
     "aoi10": f"SELECT DISTINCT h0, h8, h10 FROM {ALM_HEX} WHERE tpl_id = {{{{ID}}}}",
     "list": ("SELECT tpl_id AS id, COALESCE(NULLIF(site, ''), 'Site ' || tpl_id) || COALESCE(' (' || year || ')', '') AS name, "
              "ST_XMin(geom) AS xmin, ST_YMin(geom) AS ymin, ST_XMax(geom) AS xmax, ST_YMax(geom) AS ymax "
              "FROM read_parquet('s3://public-tpl/conservation-almanac-2024-sites.parquet') "
              "WHERE {{ALM_SET}} AND '{{ALL}}' = '0' ORDER BY name"),
     "list_params": True,
     "boundary": {"url": "https://s3-west.nrp-nautilus.io/public-tpl/conservation-almanac-2024-sites.pmtiles",
                  "source_layer": "conservation-almanac-2024-sites", "id_prop": "tpl_id", "name_prop": "site",
                  "filter": in_set("tpl_id", "{{TPL_IDS}}"),
                  "style": {"selected": "#c2410c", "selected_width": 2}}},
    {"id": "wcb", "label": "One WCB project", "singular": "WCB project",
     "description": "One California Wildlife Conservation Board project (California only)",
     "aoi": f"SELECT DISTINCT h0, h8 FROM {WCB_HEX} WHERE ProjectID = '{{{{ID}}}}'",
     "aoi10": f"SELECT DISTINCT h0, h8, h10 FROM {WCB_HEX} WHERE ProjectID = '{{{{ID}}}}'",
     "list": ("SELECT ProjectID AS id, ProjName || COALESCE(' (' || year(dtmBoardAp) || ')', '') AS name, "
              "ST_XMin(Shape) AS xmin, ST_YMin(Shape) AS ymin, ST_XMax(Shape) AS xmax, ST_YMax(Shape) AS ymax "
              "FROM read_parquet('s3://public-tpl/wcb-approved-projects.parquet') "
              "WHERE {{WCB_SET}} ORDER BY name"),
     "list_params": True,
     "boundary": {"url": "https://s3-west.nrp-nautilus.io/public-tpl/wcb-approved-projects.pmtiles",
                  "source_layer": "wcb-approved-projects", "id_prop": "ProjectID", "name_prop": "ProjName",
                  "filter": in_set("ProjectID", "{{WCB_IDS}}"),
                  "style": {"selected": "#c2410c", "selected_width": 2}}}
  ],
  "overlays": [
    {"id": "almanac", "url": "https://s3-west.nrp-nautilus.io/public-tpl/conservation-almanac-2024-sites.pmtiles",
     "source_layer": "conservation-almanac-2024-sites", "type": "fill", "above": True, "popup_priority": True,
     "paint": {"fill-color": "#2e7d32", "fill-opacity": 0.55, "fill-outline-color": "#1b5e20"},
     "popup_title": "site",
     "popup_fields": [["year", "Year"], ["acres", "Acres"], ["county", "County"], ["owner", "Owner"], ["purchase_type", "Type"]],
     "param_filters": [{"param": "set", "property": "tpl_id", "values": "tpl_ids"}],
     "legend": "<span style=\"display:inline-block;width:12px;height:12px;background:#2e7d32;opacity:.7;margin-right:6px\"></span>Conservation Almanac sites",
     "toggle": "Show Almanac sites"},
    {"id": "wcb", "url": "https://s3-west.nrp-nautilus.io/public-tpl/wcb-approved-projects.pmtiles",
     "source_layer": "wcb-approved-projects", "type": "fill", "above": True, "popup_priority": True,
     "paint": {"fill-color": "#1565c0", "fill-opacity": 0.5, "fill-outline-color": "#0d47a1"},
     "popup_title": "ProjName",
     "popup_fields": [["dtmBoardAp", "Board approval"], ["Function", "Type"], ["PrimGrante", "Grantee"], ["WCBFunding", "WCB funding ($)"], ["County", "County"]],
     "param_filters": [{"param": "set", "property": "ProjectID", "values": "wcb_ids"}],
     "legend": "<span style=\"display:inline-block;width:12px;height:12px;background:#1565c0;opacity:.7;margin-right:6px\"></span>WCB projects (California)",
     "toggle": "Show WCB projects"}
  ],
  "format": {"nodata": "—"},
  "report": {"title": "{area}", "subtitle": "{kind} · {settings}", "org": "Trust for Public Land",
             "citation": "{app}: {title}. Report generated {date}. {url}"},
  "extensions": "app/extensions.js",
  "pages": [{"id": "about", "label": "About", "file": "config/about.html", "full": True}]
}
(here / 'config/app.json').write_text(json.dumps(app, indent=2, ensure_ascii=False) + '\n')
print('wrote config/app.json')
