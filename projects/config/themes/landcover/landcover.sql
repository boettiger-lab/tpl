-- NLCD Collection 1.2: the dominant land-cover class of each res-10 cell of
-- project land in 2001 and 2025, grouped into broad classes. Conterminous US only.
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
lc AS (
  SELECT n.year, n.nlcd, p.km2
  FROM read_parquet('s3://public-land-cover/nlcd/hex/year=*/h0=*/data_0.parquet', hive_partitioning = true) n
  JOIN proj p ON n.h0 = p.h0 AND n.h10 = p.h10
  WHERE n.year IN (2001, 2025)
),
g AS (
  SELECT year, km2,
         CASE WHEN nlcd BETWEEN 41 AND 43 THEN 'Forest' WHEN nlcd = 52 THEN 'Shrubland' WHEN nlcd = 71 THEN 'Grassland'
              WHEN nlcd IN (81, 82) THEN 'Farmland' WHEN nlcd IN (90, 95) THEN 'Wetlands'
              WHEN nlcd BETWEEN 21 AND 24 THEN 'Developed' WHEN nlcd = 11 THEN 'Open water' ELSE 'Barren or ice' END AS cover
  FROM lc
),
tot AS (SELECT year, SUM(km2) AS km2 FROM g GROUP BY year),
k AS (SELECT * FROM (VALUES (1, 'Forest'), (2, 'Shrubland'), (3, 'Grassland'), (4, 'Wetlands'), (5, 'Farmland'), (6, 'Developed'), (7, 'Open water'), (8, 'Barren or ice')) v(o, cover))
SELECT k.cover,
       COALESCE(SUM(g.km2) FILTER (WHERE g.year = 2025), 0) * 247.105 AS acres_2025,
       COALESCE(SUM(g.km2) FILTER (WHERE g.year = 2001), 0) * 247.105 AS acres_2001,
       COALESCE(SUM(g.km2) FILTER (WHERE g.year = 2025), 0) / NULLIF((SELECT km2 FROM tot WHERE year = 2025), 0) AS share_2025,
       COALESCE(SUM(g.km2) FILTER (WHERE g.year = 2001), 0) / NULLIF((SELECT km2 FROM tot WHERE year = 2001), 0) AS share_2001
FROM k LEFT JOIN g ON g.cover = k.cover
GROUP BY k.o, k.cover ORDER BY k.o
