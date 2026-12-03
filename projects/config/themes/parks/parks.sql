-- ParkServe parks (TPL, 2026 release) that overlap the project land, largest
-- overlap first, with the summary repeated on every row. Residents are
-- ParkServe's own 2018 count of people within a 10-minute walk of each park.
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
pk AS MATERIALIZED (
  SELECT DISTINCT k.h0, k.h10, k.parkid
  FROM read_parquet('s3://public-tpl/parkserve-2025/parks/hex/h0=*/data_0.parquet') k
  SEMI JOIN proj p ON k.h0 = p.h0 AND k.h10 = p.h10
),
per AS (SELECT parkid, SUM(h3_cell_area(h10, 'km^2')) * 247.105 AS overlap_acres FROM pk GROUP BY parkid),
s AS (
  SELECT (SELECT COUNT(*) FROM per) AS n_parks,
         (SELECT SUM(h3_cell_area(h10, 'km^2')) FROM (SELECT DISTINCT h0, h10 FROM pk)) / NULLIF((SELECT SUM(km2) FROM proj), 0) AS park_share
)
SELECT p.park_name, per.overlap_acres, p.park_size_acres, p.sum_totpopsvca AS residents_2018, s.n_parks, s.park_share
FROM s LEFT JOIN per ON TRUE
LEFT JOIN read_parquet('s3://public-tpl/parkserve-2025/parks.parquet') p USING (parkid)
ORDER BY per.overlap_acres DESC NULLS LAST
LIMIT 25
