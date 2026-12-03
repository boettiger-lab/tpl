-- CHELSA 2.1: change in max temperature of the warmest month (BIO5), baseline
-- 1981-2010 vs SSP3-7.0 2041-2070 (median of 5 climate models), weighted by
-- the project land in each res-8 cell.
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
proj8 AS (              -- project land per res-8 cell
  SELECT h0, h8, SUM(km2) AS wt FROM proj GROUP BY h0, h8
),
base AS (
  SELECT b.h0, b.h8, b.bio5
  FROM read_parquet('s3://public-bioclimate/chelsa-2-1/baseline-1981-2010/hex/h0=*/data_0.parquet') b
  SEMI JOIN proj8 p ON b.h0 = p.h0 AND b.h8 = p.h8
),
fut AS (
  SELECT f.h0, f.h8, f.bio5_median
  FROM read_parquet('s3://public-bioclimate/chelsa-2-1/ssp370-2041-2070/hex/h0=*/data_0.parquet') f
  SEMI JOIN proj8 p ON f.h0 = p.h0 AND f.h8 = p.h8
),
c AS (
  SELECT p.wt, b.bio5 AS b5, f.bio5_median - b.bio5 AS d5
  FROM proj8 p JOIN base b ON b.h0 = p.h0 AND b.h8 = p.h8 JOIN fut f ON f.h0 = p.h0 AND f.h8 = p.h8
  WHERE NOT isnan(b.bio5 + f.bio5_median)
)
SELECT SUM(wt * b5) / SUM(wt) AS bio5_baseline_c,
       SUM(wt * d5) / SUM(wt) AS bio5_increase_c
FROM c
