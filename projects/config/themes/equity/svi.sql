-- CDC/ATSDR Social Vulnerability Index 2022 of the census tracts the project
-- land lies in: each res-10 cell takes its tract's national percentile rank
-- (RPL_THEMES), weighted by area. Tracts with no score (-999) are left out.
-- One row per national SVI decile, with the summary repeated on every row.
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
c AS MATERIALIZED (
  SELECT p.km2, 100 * any_value(s.RPL_THEMES) AS pctl
  FROM proj p
  JOIN read_parquet('s3://public-social-vulnerability/svi-2022-tract/hex/h0=*/data_0.parquet') s
    ON s.h0 = p.h0 AND s.h10 = p.h10
  WHERE s.RPL_THEMES >= 0
  GROUP BY p.h0, p.h10, p.km2
),
summary AS (
  SELECT SUM(km2 * pctl) / NULLIF(SUM(km2), 0) AS svi_pctl,
         SUM(km2) FILTER (WHERE pctl >= 75) / NULLIF(SUM(km2), 0) AS frac_land_top25,
         SUM(km2) AS scored_km2
  FROM c
),
bins AS (SELECT LEAST(CAST(floor(pctl / 10) AS INT), 9) * 10 AS lo, SUM(km2) AS km2 FROM c GROUP BY 1)
SELECT CAST(r.range AS VARCHAR) || '–' || CAST(r.range + 10 AS VARCHAR)
         || (CASE WHEN r.range = 0 THEN ' (least vulnerable)' WHEN r.range = 90 THEN ' (most vulnerable)' ELSE '' END) AS decile,
       COALESCE(b.km2, 0) * 247.105 AS acres,
       COALESCE(b.km2, 0) / NULLIF(s.scored_km2, 0) AS frac_land,
       s.svi_pctl, s.frac_land_top25
FROM range(0, 100, 10) r CROSS JOIN summary s LEFT JOIN bins b ON b.lo = r.range
ORDER BY r.range DESC
