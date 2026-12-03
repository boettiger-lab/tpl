-- Residents near the project land: ACS 2020-2024 block-group population on
-- the res-8 cells the projects touch and their immediate neighbours (about
-- 1.5 km), each block group spread evenly over its res-10 cells.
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
near AS MATERIALIZED (   -- res-8 cells within one ring of the project land
  SELECT DISTINCT h3_cell_to_parent(n, 0) AS h0, n AS h8
  FROM (SELECT DISTINCT UNNEST(h3_grid_disk(h8, 1)) AS n FROM (SELECT DISTINCT h8 FROM proj))
),
bg AS (
  SELECT b.h0, b.h8, b.h10, b.GEOID
  FROM read_parquet('s3://public-census/acs-2020-2024/blockgroup/hex/h0=*/data_0.parquet') b
  SEMI JOIN near n ON b.h0 = n.h0 AND b.h8 = n.h8
),
w AS (
  SELECT GEOID, COUNT(*) AS cells_near FROM bg GROUP BY GEOID
),
tot AS (
  SELECT b.GEOID, COUNT(*) AS cells_all, any_value(b.TotPop) AS pop, any_value(b.MHHI) AS income
  FROM read_parquet('s3://public-census/acs-2020-2024/blockgroup/hex/h0=*/data_0.parquet') b
  WHERE b.h0 IN (SELECT DISTINCT h0 FROM near) AND b.GEOID IN (SELECT GEOID FROM w)
  GROUP BY b.GEOID
)
SELECT SUM(t.pop * w.cells_near / t.cells_all) AS pop_near,
       SUM(t.pop * w.cells_near / t.cells_all * t.income) FILTER (WHERE t.income > 0)
         / NULLIF(SUM(t.pop * w.cells_near / t.cells_all) FILTER (WHERE t.income > 0), 0) AS income_near
FROM w JOIN tot t USING (GEOID)
