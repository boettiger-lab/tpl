-- Share of the project land in each hazard: FEMA 100-year floodplain (SFHA),
-- NOAA 5 ft sea-level-rise inundation, MTBS large wildfires 2015-2024, and
-- USFS Wildfire Hazard Potential 2023 classes High and Very High (res-9).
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
fl AS (
  SELECT f.h0, f.h10, MAX(CASE WHEN f.SFHA_TF = 'T' THEN 1 ELSE 0 END) AS in100
  FROM read_parquet('s3://public-hazard/flood-hazard/hex/h0=*/data_0.parquet') f
  SEMI JOIN proj p ON f.h0 = p.h0 AND f.h10 = p.h10
  GROUP BY f.h0, f.h10
),
slr AS (
  SELECT DISTINCT s.h0, s.h10
  FROM read_parquet('s3://public-hazard/sea-level-rise/hex/h0=*/data_0.parquet') s
  SEMI JOIN proj p ON s.h0 = p.h0 AND s.h10 = p.h10
),
burn AS (
  SELECT DISTINCT f.h0, f.h10
  FROM read_parquet('s3://public-fire/mtbs-perimeters-1984-2024/hex/h0=*/data_0.parquet') f
  SEMI JOIN proj p ON f.h0 = p.h0 AND f.h10 = p.h10
  WHERE year(f.Ig_Date) BETWEEN 2015 AND 2024 AND f.Incid_Type IN ('Wildfire', 'Wildland Fire Use')
),
whp AS (
  SELECT x.h0, x.h9, MAX(CASE WHEN x.whp_class IN (4, 5) THEN 1 ELSE 0 END) AS hi
  FROM (
    SELECT h0, h8, h9, whp_class FROM read_parquet('s3://public-fire/whp-2023-classified-conus/hex/h0=*/data_0.parquet')
    UNION ALL
    SELECT h0, h8, h9, whp_class FROM read_parquet('s3://public-fire/whp-2023-classified-ak/hex/h0=*/data_0.parquet')
  ) x SEMI JOIN (SELECT DISTINCT h0, h8 FROM proj) p ON x.h0 = p.h0 AND x.h8 = p.h8
  GROUP BY x.h0, x.h9
),
c AS (
  SELECT p.km2, COALESCE(fl.in100, 0) AS in100, (s.h10 IS NOT NULL)::INT AS inslr,
         (b.h10 IS NOT NULL)::INT AS burned, COALESCE(w.hi, 0) AS whp_hi
  FROM proj p
  LEFT JOIN fl ON fl.h0 = p.h0 AND fl.h10 = p.h10
  LEFT JOIN slr s ON s.h0 = p.h0 AND s.h10 = p.h10
  LEFT JOIN burn b ON b.h0 = p.h0 AND b.h10 = p.h10
  LEFT JOIN whp w ON w.h0 = p.h0 AND w.h9 = h3_cell_to_parent(p.h10, 9)
)
SELECT SUM(km2) * 247.105 AS land_acres,
       SUM(km2 * in100) / SUM(km2) AS fld100_share,
       SUM(km2 * inslr) / SUM(km2) AS slr5ft_share,
       SUM(km2 * burned) / SUM(km2) AS burned_share,
       SUM(km2 * burned) * 247.105 AS burned_acres,
       SUM(km2 * whp_hi) / SUM(km2) AS whp_high_share
FROM c
