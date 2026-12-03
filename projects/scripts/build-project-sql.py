#!/usr/bin/env python3
"""Write the Projects theme's SQL (config/themes/projects/*.sql) from one shared prelude.

A *project* here is a piece of land, not a record:

- WCB records one row per board action (the grant, then augmentations, fund
  shifts, changes of scope and later phases), most of them repeating the same
  polygon. WCB records with nearly the same footprint in the area (shared cells
  90% or more of the larger record's) are one group, anchored on the largest
  record. A group is one project; its awards add up. A record merely lying
  inside a larger one (a purchase inside a conservation plan's area) stays its
  own project.
- A WCB group and an Almanac site of the set that cover mostly the same land
  (shared cells half or more of each) are one project: the site, with its
  funding plus the WCB awards (the Almanac's funding table holds almost no WCB
  money).
- Acres are mapped footprint, the area of each project's res-10 cells in the
  area. The report's total is the union of every project's cells, so each acre
  counts once. Recorded acres stay as a detail.

Funding is allocated by the share of each record's cells inside the area.

Edit this script, not the SQL files, then run it.
"""
from pathlib import Path

here = Path(__file__).resolve().parent.parent
out = here / 'config' / 'themes' / 'projects'

ALM_HEX = "read_parquet('s3://public-tpl/conservation-almanac-2024-sites/hex/h0=*/data_0.parquet')"
WCB_HEX = "read_parquet('s3://public-tpl/wcb-approved-projects/hex/h0=*/data_0.parquet')"
SITES = "read_parquet('s3://public-tpl/conservation-almanac-2024-sites.parquet')"
FUNDING = "read_parquet('s3://public-tpl/conservation-almanac-2024-funding.parquet')"
WCB = "read_parquet('s3://public-tpl/wcb-approved-projects.parquet')"

PRELUDE = f"""WITH aoi10 AS MATERIALIZED ({{{{AOI10}}}}),
alm AS MATERIALIZED (   -- Almanac site cells of the chosen project set inside the area
  SELECT DISTINCT s.h0, s.h8, s.h10, s.tpl_id
  FROM {ALM_HEX} s
  JOIN aoi10 a ON s.h0 = a.h0 AND s.h10 = a.h10
  WHERE {{{{ALM_PICK}}}}
),
wcb AS MATERIALIZED (   -- WCB record cells of the chosen project set inside the area
  SELECT DISTINCT w.h0, w.h8, w.h10, w.ProjectID
  FROM {WCB_HEX} w
  JOIN aoi10 a ON w.h0 = a.h0 AND w.h10 = a.h10
  WHERE {{{{WCB_PICK}}}}
),
alm_hit AS (SELECT tpl_id, COUNT(*) AS cells_in, SUM(h3_cell_area(h10, 'km^2')) * 247.105 AS fp_acres FROM alm GROUP BY tpl_id),
alm_tot AS (            -- each site's whole footprint, to allocate its funding by the share inside the area
  SELECT tpl_id, COUNT(DISTINCT h10) AS cells_all
  FROM {ALM_HEX}
  WHERE h0 IN (SELECT DISTINCT h0 FROM aoi10) AND tpl_id IN (SELECT tpl_id FROM alm_hit)
  GROUP BY tpl_id
),
fund AS (
  SELECT tpl_id, SUM(amount) AS amount, COUNT(*) AS n_fund
  FROM {FUNDING}
  WHERE tpl_id IN (SELECT tpl_id FROM alm_hit)
  GROUP BY tpl_id
),
wcb_hit AS (SELECT ProjectID, COUNT(*) AS cells_in FROM wcb GROUP BY ProjectID),
wcb_tot AS (
  SELECT ProjectID, COUNT(DISTINCT h10) AS cells_all
  FROM {WCB_HEX}
  WHERE h0 IN (SELECT DISTINCT h0 FROM aoi10) AND ProjectID IN (SELECT ProjectID FROM wcb_hit)
  GROUP BY ProjectID
),
wcb_pair AS (           -- cells two WCB records share in the area (a record shares all of its own)
  SELECT x.ProjectID AS a, y.ProjectID AS b, COUNT(*) AS shared
  FROM wcb x JOIN wcb y ON x.h0 = y.h0 AND x.h10 = y.h10
  GROUP BY ALL
),
wcb_grp AS (            -- each record's group: the largest record with nearly the same footprint (itself if none)
  SELECT p.a AS ProjectID, first(p.b ORDER BY hb.cells_in DESC, p.b) AS grp
  FROM wcb_pair p JOIN wcb_hit ha ON ha.ProjectID = p.a JOIN wcb_hit hb ON hb.ProjectID = p.b
  WHERE p.shared >= 0.9 * GREATEST(ha.cells_in, hb.cells_in)
  GROUP BY p.a
),
wcb_on_alm AS (         -- a group and a site sharing half or more of each one's cells are one project
  SELECT g.grp, first(g.tpl_id ORDER BY g.n DESC, g.tpl_id) AS tpl_id
  FROM (SELECT gr.grp, a.tpl_id, COUNT(DISTINCT w.h10) AS n
        FROM wcb w JOIN wcb_grp gr USING (ProjectID)
        JOIN alm a ON a.h0 = w.h0 AND a.h10 = w.h10
        GROUP BY ALL) g
  JOIN (SELECT gr.grp, COUNT(DISTINCT w.h10) AS cells FROM wcb w JOIN wcb_grp gr USING (ProjectID) GROUP BY ALL) c USING (grp)
  JOIN alm_hit ah ON ah.tpl_id = g.tpl_id
  WHERE g.n >= 0.5 * c.cells AND g.n >= 0.5 * ah.cells_in
  GROUP BY g.grp
),
wrec AS (               -- every WCB record in the area, with its group, its home and its award inside the area
  SELECT p.ProjectID, gr.grp, oa.tpl_id AS on_site, p.ProjName, year(p.dtmBoardAp) AS year, p.Function, p.County,
         p.PrimGrante, GREATEST(p.Acres, 0) AS acres, h.cells_in / t.cells_all AS share,
         p.WCBFunding * h.cells_in / t.cells_all AS award_in
  FROM wcb_hit h JOIN wcb_tot t USING (ProjectID) JOIN wcb_grp gr USING (ProjectID)
  LEFT JOIN wcb_on_alm oa ON oa.grp = gr.grp
  JOIN {WCB} p USING (ProjectID)
),
wgrp AS (               -- one row per WCB group not folded into an Almanac site
  SELECT r.grp, COUNT(*) AS n_records, MIN(r.year) AS year, MAX(r.year) AS last_year, SUM(r.award_in) AS wcb_in,
         any_value(r.ProjName) FILTER (WHERE r.ProjectID = r.grp) AS name,
         any_value(r.County) FILTER (WHERE r.ProjectID = r.grp) AS county,
         any_value(r.PrimGrante) FILTER (WHERE r.ProjectID = r.grp) AS holder,
         any_value(r.acres * r.share) FILTER (WHERE r.ProjectID = r.grp) AS rec_acres_in,
         any_value(r.share) FILTER (WHERE r.ProjectID = r.grp) AS share,
         CASE WHEN bool_or(r.Function = 'Fee Title') THEN 'Fee purchase'
              WHEN bool_or(r.Function = 'Conservation Easement') THEN 'Easement'
              WHEN bool_or(r.Function = 'Restoration/Enhancement') THEN 'Restoration grant'
              WHEN bool_or(r.Function = 'Public Access') THEN 'Public access grant'
              ELSE 'Other or unknown' END AS ptype
  FROM wrec r WHERE r.on_site IS NULL GROUP BY r.grp
),
wgrp_fp AS (
  SELECT gr.grp, SUM(h3_cell_area(h10, 'km^2')) * 247.105 AS fp_acres
  FROM (SELECT DISTINCT w.h0, w.h10, gr.grp FROM wcb w JOIN wcb_grp gr USING (ProjectID)) gr
  GROUP BY gr.grp
),
on_site AS (SELECT on_site AS tpl_id, COUNT(*) AS n_records, SUM(award_in) AS wcb_in FROM wrec WHERE on_site IS NOT NULL GROUP BY 1),
prj AS (                -- one row per project: a piece of land
  SELECT 'Almanac' AS source, 'site' AS kind, CAST(s.tpl_id AS VARCHAR) AS id,
         COALESCE(NULLIF(s.site, ''), 'Site ' || s.tpl_id) AS name, s.state_id AS state, s.county, s.year,
         CASE s.purchase_type WHEN 'FSP' THEN 'Fee purchase' WHEN 'ESM' THEN 'Easement' ELSE 'Other or unknown' END AS ptype,
         s.owner AS holder, h.fp_acres, s.acres * h.cells_in / t.cells_all AS rec_acres_in, h.cells_in / t.cells_all AS share,
         f.amount * h.cells_in / t.cells_all AS alm_in, o.wcb_in, COALESCE(o.n_records, 0) AS n_wcb_records
  FROM alm_hit h JOIN alm_tot t USING (tpl_id)
  JOIN {SITES} s USING (tpl_id)
  LEFT JOIN fund f USING (tpl_id)
  LEFT JOIN on_site o USING (tpl_id)
  UNION ALL
  SELECT 'WCB', 'wcb', g.grp, g.name, 'CA',
         CASE WHEN g.county IN ('Multiple', 'Statewide') THEN g.county ELSE g.county || ' County' END, g.year,
         g.ptype, g.holder, fp.fp_acres, g.rec_acres_in, g.share, NULL, g.wcb_in, g.n_records
  FROM wgrp g JOIN wgrp_fp fp USING (grp)
)"""

HEADER = """-- {what}
-- A project is a piece of land: WCB board actions on nearly the same footprint
-- (90% or more of the larger record's cells shared) are one project, and a WCB
-- group and an Almanac site sharing half or more of each one's cells are one.
-- Acres are mapped footprint; funding is allocated by the share of each
-- record's cells inside the area. Generated by scripts/build-project-sql.py.
"""

QUERIES = {
    'projects': ("One row per project with any footprint in the area, with the area's totals on every row.", """,
summary AS (
  SELECT COUNT(*) AS n_projects,
         COUNT(*) FILTER (WHERE source = 'Almanac') AS n_almanac,
         COUNT(*) FILTER (WHERE source = 'WCB') AS n_wcb,
         (SELECT COUNT(*) FROM wrec) AS wcb_records_total,
         (SELECT COUNT(*) FROM wrec) - COUNT(*) FILTER (WHERE source = 'WCB') AS n_merged,
         (SELECT SUM(h3_cell_area(h10, 'km^2')) * 247.105 FROM (SELECT DISTINCT h0, h10 FROM alm UNION SELECT DISTINCT h0, h10 FROM wcb)) AS total_acres,
         SUM(rec_acres_in) AS recorded_acres,
         SUM(COALESCE(alm_in, 0) + COALESCE(wcb_in, 0)) AS total_funding,
         MIN(year) AS first_year, MAX(year) AS last_year
  FROM prj
)
SELECT r.source, r.kind, r.id, r.name, r.state, r.county, r.year, r.ptype, r.holder,
       r.fp_acres AS acres_in, r.rec_acres_in, r.share, r.alm_in, r.wcb_in,
       COALESCE(r.alm_in, 0) + COALESCE(r.wcb_in, 0) AS funding, r.n_wcb_records,
       s.*, CAST(s.first_year AS VARCHAR) || '–' || CAST(s.last_year AS VARCHAR) AS years
FROM summary s LEFT JOIN prj r ON TRUE
ORDER BY acres_in DESC NULLS LAST
"""),
    'by_decade': ("Mapped acres by decade of protection (Almanac year, or a WCB group's first board approval).", """
SELECT CAST(dec AS VARCHAR) || 's' AS decade,
       COALESCE(SUM(fp_acres) FILTER (WHERE source = 'Almanac'), 0) AS almanac_acres,
       COALESCE(SUM(fp_acres) FILTER (WHERE source = 'WCB'), 0) AS wcb_acres,
       COUNT(*) AS projects
FROM (SELECT *, CAST(FLOOR(year / 10) * 10 AS INT) AS dec FROM prj WHERE year > 0)
GROUP BY dec ORDER BY dec
"""),
    'by_type': ("Mapped acres by kind of protection.", """
SELECT ptype, COUNT(*) AS projects,
       COALESCE(SUM(fp_acres) FILTER (WHERE source = 'Almanac'), 0) AS almanac_acres,
       COALESCE(SUM(fp_acres) FILTER (WHERE source = 'WCB'), 0) AS wcb_acres
FROM prj GROUP BY ptype ORDER BY projects DESC
"""),
    'by_funder': ("Recorded funding by funder type: Almanac transactions by sponsor type, and every WCB award as state funding.", f""",
alm_f AS (
  SELECT CASE f.sponsor_type WHEN 'FED' THEN 'Federal' WHEN 'STAT' THEN 'State' WHEN 'LOC' THEN 'Local'
              WHEN 'PRIV' THEN 'Private and nonprofit' WHEN 'NGO' THEN 'Private and nonprofit' WHEN 'LTNP' THEN 'Private and nonprofit'
              WHEN 'TRB' THEN 'Tribal' ELSE 'Unknown' END AS funder,
         f.amount * r.share AS usd
  FROM {FUNDING} f
  JOIN prj r ON r.source = 'Almanac' AND r.id = CAST(f.tpl_id AS VARCHAR)
  WHERE f.tpl_id IN (SELECT tpl_id FROM alm_hit)
),
all_f AS (
  SELECT funder, usd, 'Almanac' AS source FROM alm_f
  UNION ALL
  SELECT 'State', award_in, 'WCB' FROM wrec
)
SELECT funder,
       COALESCE(SUM(usd) FILTER (WHERE source = 'Almanac'), 0) AS almanac_usd,
       COALESCE(SUM(usd) FILTER (WHERE source = 'WCB'), 0) AS wcb_usd
FROM all_f GROUP BY funder ORDER BY SUM(usd) DESC NULLS LAST
"""),
}

for name, (what, tail) in QUERIES.items():
    (out / f'{name}.sql').write_text(HEADER.format(what=what) + PRELUDE + tail)
    print('wrote', out / f'{name}.sql')
