-- The ten species with the most designated critical habitat on the project land.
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
ch AS (
  SELECT DISTINCT c.sciname, c.comname, c.listing_st, c.h0, c.h8
  FROM read_parquet('s3://public-usfws/critical-habitat/final/hex/h0=*/data_0.parquet') c
  SEMI JOIN proj8 p ON c.h0 = p.h0 AND c.h8 = p.h8
  WHERE c.listing_st IN ('Endangered', 'Threatened')
)
SELECT ch.comname AS common_name, ch.sciname AS scientific_name, ch.listing_st AS listing,
       SUM(p.wt) * 247.105 AS ch_acres
FROM ch JOIN proj8 p ON p.h0 = ch.h0 AND p.h8 = ch.h8
GROUP BY ALL ORDER BY ch_acres DESC LIMIT 10
