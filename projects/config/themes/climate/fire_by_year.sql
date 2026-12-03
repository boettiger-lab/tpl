-- MTBS wildfire and prescribed-fire acres on the project land by year,
-- 2015-2024 (res-10 cells, each counted once per year).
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
f AS (
  SELECT DISTINCT f.h0, f.h10, year(f.Ig_Date) AS yr, f.Incid_Type = 'Prescribed Fire' AS rx
  FROM read_parquet('s3://public-fire/mtbs-perimeters-1984-2024/hex/h0=*/data_0.parquet') f
  SEMI JOIN proj p ON f.h0 = p.h0 AND f.h10 = p.h10
  WHERE year(f.Ig_Date) BETWEEN 2015 AND 2024 AND f.Incid_Type IN ('Wildfire', 'Wildland Fire Use', 'Prescribed Fire')
),
yrs AS (SELECT UNNEST(range(2015, 2025)) AS yr)
SELECT CAST(y.yr AS VARCHAR) AS year,
       COALESCE((SELECT SUM(h3_cell_area(h10, 'km^2')) FROM f WHERE f.yr = y.yr AND NOT f.rx), 0) * 247.105 AS wildfire_ac,
       COALESCE((SELECT SUM(h3_cell_area(h10, 'km^2')) FROM f WHERE f.yr = y.yr AND f.rx), 0) * 247.105 AS rx_burn_ac
FROM yrs y ORDER BY y.yr
