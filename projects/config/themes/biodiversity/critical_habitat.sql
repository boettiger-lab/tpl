-- USFWS final critical habitat for endangered and threatened species on the
-- project land: species count and acres, on whole res-8 cells.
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
  SELECT DISTINCT c.h0, c.h8, c.sciname, c.listing_st
  FROM read_parquet('s3://public-usfws/critical-habitat/final/hex/h0=*/data_0.parquet') c
  SEMI JOIN proj8 p ON c.h0 = p.h0 AND c.h8 = p.h8
  WHERE c.listing_st IN ('Endangered', 'Threatened')
)
SELECT (SELECT COUNT(DISTINCT sciname) FROM ch) AS n_ch_species,
       (SELECT COUNT(DISTINCT sciname) FILTER (WHERE listing_st = 'Endangered') FROM ch) AS n_ch_endangered,
       COALESCE(SUM(p.wt), 0) * 247.105 AS ch_acres,
       SUM(p.wt) / NULLIF((SELECT SUM(wt) FROM proj8), 0) AS ch_share
FROM proj8 p SEMI JOIN ch ON ch.h0 = p.h0 AND ch.h8 = p.h8
