-- Each measure, with the area's totals on every row.
-- TPL LandVote conservation ballot measures (1988-2025) whose jurisdiction
-- (state, county, city or special district) covers any of the area's project
-- land, on resolution-8 cells. Multi-place measures are counted once.
WITH aoi10 AS MATERIALIZED ({{AOI10}}),
alm AS MATERIALIZED (   -- Almanac site cells of the chosen project set inside the area
  SELECT DISTINCT s.h0, s.h8, s.h10, s.tpl_id
  FROM read_parquet('s3://public-tpl/conservation-almanac-2024-sites/hex/h0=*/data_0.parquet') s
  JOIN aoi10 a ON s.h0 = a.h0 AND s.h10 = a.h10
  WHERE {{ALM_PICK}}
),
wcb AS MATERIALIZED (   -- WCB project cells of the chosen project set inside the area
  SELECT DISTINCT w.h0, w.h8, w.h10, w.ProjectID
  FROM read_parquet('s3://public-tpl/wcb-approved-projects/hex/h0=*/data_0.parquet') w
  JOIN aoi10 a ON w.h0 = a.h0 AND w.h10 = a.h10
  WHERE {{WCB_PICK}}
),
proj AS MATERIALIZED (  -- the union of the project footprints: res-10 cells and their area
  SELECT h0, h8, h10, h3_cell_area(h10, 'km^2') AS km2
  FROM (SELECT h0, h8, h10 FROM alm UNION SELECT h0, h8, h10 FROM wcb)
),
lvm AS MATERIALIZED (  -- LandVote measures whose jurisdiction covers any project land, in the chosen years
  SELECT DISTINCT l.landvote_id
  FROM read_parquet('s3://public-tpl/landvote/hex/h0=*/data_0.parquet') l
  SEMI JOIN (SELECT DISTINCT h0, h8 FROM proj) p ON l.h0 = p.h0 AND l.h8 = p.h8
  WHERE l.year BETWEEN {{YEAR_MIN}} AND {{YEAR_MAX}}
),
m AS (                  -- one row per measure: the file repeats a measure once per place it spans
  SELECT landvote_id, any_value(year) AS year, any_value(date) AS date, any_value(state) AS state,
         any_value(jurisdiction) AS jurisdiction,
         string_agg(DISTINCT COALESCE(NULLIF(municipal, ''), NULLIF(county, ''), 'Statewide'), ', ') AS place,
         any_value(status) AS status, any_value(status) LIKE 'Pass%' AS passed,
         any_value(percent_yes) AS percent_yes, any_value(finance_mechanism) AS mechanism,
         any_value(purpose) AS purpose,
         any_value(conservation_funds_at_stake) AS cons_at_stake,
         any_value(conservation_funds_approved) AS cons_approved
  FROM read_parquet('s3://public-tpl/landvote.parquet')
  WHERE landvote_id IN (SELECT landvote_id FROM lvm)
  GROUP BY landvote_id
)
,
s AS (
  SELECT COUNT(*) AS n_measures, COUNT(*) FILTER (WHERE passed) AS n_passed,
         COUNT(*) FILTER (WHERE passed) / NULLIF(COUNT(*), 0) AS pass_rate,
         SUM(cons_approved) FILTER (WHERE passed) AS funds_approved,
         SUM(cons_at_stake) AS funds_at_stake
  FROM m
)
SELECT m.*, s.* FROM s LEFT JOIN m ON TRUE
ORDER BY m.year DESC NULLS LAST, m.cons_approved DESC NULLS LAST
