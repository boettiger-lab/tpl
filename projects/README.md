# TPL Projects Explorer

A [glen-charts](https://github.com/SchmidtDSE/glen-charts) page, served at <https://tpl.nrp-nautilus.io/projects/>, that summarises Trust for Public Land projects in an area and describes the land under them. There is no LLM: every panel is fixed SQL sent through the app's `/api/mcp` proxy to the duckdb-geo MCP server.

**Status: prototype.** The choices below are first cuts for discussion.

## What it does

- **Projects:** Conservation Almanac 2024 sites and California WCB approved projects. The **Projects** setting picks TPL projects (default) or every project in both sources. The **Years** slider keeps projects protected (Almanac year) or approved (WCB board date) in a span of years, on the map and in every section; the full span applies no filter, so projects with no year stay in. A project's own area and its Project tab ignore the years.
- **Areas:** the whole United States, a state or one or more counties (click them on the map, or search), a drawn or uploaded polygon, or a single Almanac or WCB project.
- **Report:** a project summary (count, acres, recorded funding, by decade, kind and funder type, and a table of projects) a **Ballot measures** section (TPL LandVote conservation finance measures whose jurisdiction covers any project land, filtered by election year), and sections on the union of the project footprints: climate risk, biodiversity, carbon, land cover change (2001–2025), parks and access, and communities. Climate, biodiversity and communities follow the [tpl-cities](https://github.com/boettiger-lab/tpl-cities) US themes. Tiles compare with every project of the same set in the United States.
- **Project details:** clicking a project on the map, or its name in the table, opens the **Project** tab: its records (Almanac site and funding, or the WCB record), the fields that name TPL, and a few figures on its land. **Full report on this project** runs the whole report on its footprint. Link to a project with `project=site:<tpl_id>` or `project=wcb:<ProjectID>` in the hash, e.g. `#state?state=CA&project=wcb:2023256`.

## Which projects are TPL's

The public Almanac has no TPL-project field. A TPL project here is:

- an Almanac site whose funding sponsor, program, data provider or source, or whose owner, manager, easement holder, notes or name, names TPL;
- a WCB project whose grantee, name or notes name TPL.

The records spell TPL many ways: "The Trust for Public Land", "TRUST FOR PUBLIC LAND", "Trust For Public Land", "Trust for Public Lands", "TPL", "TPL/Bixby II", "DACF/TPL", "Hillary Merritt, TPL", "TPL Senior Project Manager". The rule matches "trust for (the) public land(s)" in any case and the capitalised abbreviation `TPL` or `T.P.L.` as a word. It first removes the Almanac's bookkeeping notes, which mention TPL without meaning TPL took part: "overlapped with TPL ID 10432695", "TPL unique ID", "dissolved by TPL to align with the GIS data", "based on TPL website". Other land trusts with similar names ("Grafton Public Land Trust", "Kauai Public Land Trust") do not match.

That gives 444 Almanac sites and 25 WCB projects. 140 of the sites match only because TPL is the data provider or source of their funding records (TPL staff or TPL files), such as Crocker Mountain (ME), Mayo River State Park (VA) and Franconia St. Croix Bluffs (MN). The rule is the `ALM_SET` and `WCB_SET` tokens in `config/app.json`, which every query uses. The map can't run SQL, so it filters on the id lists in `config/tpl-ids.json`. To regenerate those lists, run `scripts/tpl-ids.sql` and then `python3 scripts/build-app-json.py`.

**Sites missing from the H3 layer:** the Almanac hex asset drops sites too small to hold a resolution-10 cell. 65 of the 444 TPL sites are missing, 52 of them in New Jersey (median 0.2 acres, 32 acres in all), so they are left out of counts. The fix belongs in the hex pipeline: give a polygon smaller than a cell the cell under its centroid.

**One project per piece of land:** WCB records one row per board action (the grant, then augmentations, fund shifts, changes of scope and later phases), most repeating the same polygon: 1,312 pairs of WCB records have identical geometry. WCB records whose footprints nearly coincide (shared resolution-10 cells 90% or more of the larger record's) are one project, with their awards added up; a record that merely lies inside a larger one, such as a purchase inside a conservation plan's area, stays its own project. A WCB project and an Almanac site of the set that share half or more of each one's cells are one project, the Almanac site, with the WCB awards added to its funding (the Almanac's funding table holds only six WCB transactions). Acres are mapped footprint, and the total is the union of every project's cells, so each acre counts once. The Almanac itself has one row per site; a site's funding table rows (one per sponsor or program) are summed. In California this turns 3,915 WCB records into 3,105 projects (25 TPL records into 23). The rules are in `scripts/build-project-sql.py`, which writes the Projects theme's SQL; a proper project id belongs in the data: SchmidtDSE/geo-workflows#1121.

## Files

```
index.html                 page; pins glen-charts v0.23.1
app/extensions.js          the project table chart and the Project tab (a glen-charts view)
app/style.css              palette
config/app.json            generated by scripts/build-app-json.py; edit the script, not the JSON
config/themes/<id>/        theme.json + SQL (the projects theme's SQL is written by scripts/build-project-sql.py)
data/                      precomputed lists and the nationwide results for the TPL set
```

Every theme query starts with the same CTEs: `aoi10` (the area's cells), `alm` and `wcb` (project cells of the set inside the area) and `proj` (their union). `alm` and `wcb` filter on `{{ALM_PICK}}` and `{{WCB_PICK}}`, which `app/extensions.js` builds from the set's `ALM_SET` / `WCB_SET` rule and the Years range.

## Precompute

```sh
MCP_URL=https://tpl.nrp-nautilus.io/api/mcp npx github:SchmidtDSE/glen-charts#v0.23.1 precompute --site projects lists
MCP_URL=https://tpl.nrp-nautilus.io/api/mcp npx github:SchmidtDSE/glen-charts#v0.23.1 precompute --site projects statewide
```

Run both after changing any SQL, because the browser serves a precomputed file before it runs a query live. Then run `python3 scripts/trim-statewide.py`, which keeps the 200 largest projects in the nationwide lists (the All set has 56,000).

## Deploy

`k8s/deployment.yaml` copies this folder into the pod. Push to `main`, then `kubectl rollout restart deployment/tpl -n schmidtdse`.
