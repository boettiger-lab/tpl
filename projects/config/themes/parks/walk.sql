-- Residents within a 10-minute walk of the ParkServe parks that overlap the
-- project land: ACS 2020-2024 block-group population spread evenly over each
-- block group's res-10 cells, counted on the cells inside those parks'
-- ParkServe walk zones.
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
pids AS (
  SELECT DISTINCT k.parkid
  FROM read_parquet('s3://public-tpl/parkserve-2025/parks/hex/h0=*/data_0.parquet') k
  SEMI JOIN proj p ON k.h0 = p.h0 AND k.h10 = p.h10
),
svc AS MATERIALIZED (
  SELECT DISTINCT s.h0, s.h10
  FROM read_parquet('s3://public-tpl/parkserve-2025/service-areas/hex/h0=*/data_0.parquet') s
  WHERE s.h0 IN (SELECT DISTINCT h0 FROM proj) AND s.parkid IN (SELECT parkid FROM pids)
),
bg AS (
  SELECT b.GEOID, COUNT(*) AS cells_in
  FROM read_parquet('s3://public-census/acs-2020-2024/blockgroup/hex/h0=*/data_0.parquet') b
  SEMI JOIN svc ON b.h0 = svc.h0 AND b.h10 = svc.h10
  GROUP BY b.GEOID
),
tot AS (
  SELECT b.GEOID, COUNT(*) AS cells_all, any_value(b.TotPop) AS pop, any_value(b.MHHI) AS income
  FROM read_parquet('s3://public-census/acs-2020-2024/blockgroup/hex/h0=*/data_0.parquet') b
  WHERE b.h0 IN (SELECT DISTINCT h0 FROM svc) AND b.GEOID IN (SELECT GEOID FROM bg)
  GROUP BY b.GEOID
)
SELECT COALESCE(SUM(t.pop * bg.cells_in / t.cells_all), 0) AS walk_pop,
       SUM(t.pop * bg.cells_in / t.cells_all) FILTER (WHERE t.income > 0 AND t.income < 80000)
         / NULLIF(SUM(t.pop * bg.cells_in / t.cells_all) FILTER (WHERE t.income > 0), 0) AS walk_low_income_share
FROM bg JOIN tot t USING (GEOID)
