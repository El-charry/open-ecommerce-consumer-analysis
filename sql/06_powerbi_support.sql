/* =====================================================================
   Open E-commerce 1.0 — 06_powerbi_support.sql
   Objects created to support the Power BI model (Phase 4).
   Safe to re-run: every block checks whether the object already exists.

   Part A (already executed during pages 1–3, kept here for the record):
     - mart.dim_date.covid_order      sort order for covid_period
     - ix_purchases_asin              index to build dim_product fast
     - mart.dim_product               products with 30+ buyers (privacy rule)
   Part B (page 4 — Customers):
     - mart.agg_customer_decile       10 rows, spend share by customer decile
     - mart.agg_return_interval       4 rows, return interval percentiles

   Why aggregated tables for page 4:
     Deciles and per-person intervals need one row per customer first.
     Computing them in SQL keeps the .pbix light (14 rows instead of
     per-customer logic in DAX) and no individual-level result reaches
     Power BI. Trade-off: these two visuals do NOT react to slicers —
     they always describe the full window Jan 2018 – Oct 2022.
   ===================================================================== */
USE OpenEcommerce;
GO

/* ---------------------------------------------------------------------
   PART A — already executed (re-run does nothing)
   --------------------------------------------------------------------- */
IF COL_LENGTH('mart.dim_date', 'covid_order') IS NULL
BEGIN
    ALTER TABLE mart.dim_date ADD covid_order TINYINT;
END
GO
UPDATE mart.dim_date
SET covid_order = CASE covid_period WHEN 'Pre-COVID'  THEN 1
                                    WHEN 'COVID'      THEN 2
                                    WHEN 'Post-COVID' THEN 3 END
WHERE covid_order IS NULL;                                   -- 2,557 rows first time
GO

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'ix_purchases_asin')
    CREATE INDEX ix_purchases_asin ON clean.purchases (asin);
GO

IF OBJECT_ID('mart.dim_product', 'U') IS NULL
BEGIN
    WITH compradores AS (
        SELECT asin
        FROM clean.purchases
        WHERE is_gift_card = 0 AND in_analysis_window = 1 AND asin IS NOT NULL
        GROUP BY asin
        HAVING COUNT(DISTINCT response_id) >= 30            -- privacy rule
    )
    SELECT c.asin, x.title
    INTO mart.dim_product
    FROM compradores AS c
    CROSS APPLY (SELECT TOP 1 p.title FROM clean.purchases AS p
                 WHERE p.asin = c.asin AND p.title IS NOT NULL) AS x;   -- 1,369 rows

    ALTER TABLE mart.dim_product ALTER COLUMN asin NVARCHAR(50) NOT NULL;
    ALTER TABLE mart.dim_product ADD CONSTRAINT pk_dim_product PRIMARY KEY CLUSTERED (asin);
END
GO

/* ---------------------------------------------------------------------
   PART B1 — mart.agg_customer_decile (page 4, column chart)
   Expected:
   decile  pct_spend  pct_cumulative  avg_purchase_days  segment
     1       36.6        36.6              467           High value
     2       19.1        55.7              288           High value
     3       13.4        69.1              214           Core
     4        9.8        78.9              160           Core
     5        7.4        86.2              126           Core
     6        5.5        91.7               97           Occasional
     7        3.9        95.6               72           Occasional
     8        2.5        98.1               46           Occasional
     9        1.4        99.5               27           Occasional
    10        0.5       100.0               11           Occasional
   Min / max per decile are deliberately NOT stored (they expose individuals).
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS mart.agg_customer_decile;
GO
WITH por_consumidor AS (
    SELECT response_id,
           SUM(line_spend)            AS gasto,
           COUNT(DISTINCT order_date) AS dias_compra
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
),
deciles AS (
    SELECT *, NTILE(10) OVER (ORDER BY gasto DESC) AS decil
    FROM por_consumidor
)
SELECT
    CAST(decil AS TINYINT)                                         AS decile,
    CONCAT('D', decil)                                             AS decile_label,
    COUNT(*)                                                       AS consumers,
    CAST(SUM(gasto) AS DECIMAL(14,2))                              AS spend,
    CAST(SUM(gasto) / SUM(SUM(gasto)) OVER () AS DECIMAL(6,4))     AS pct_spend,
    CAST(SUM(SUM(gasto)) OVER (ORDER BY decil ROWS UNBOUNDED PRECEDING)
         / SUM(SUM(gasto)) OVER () AS DECIMAL(6,4))                AS pct_cumulative,
    AVG(dias_compra)                                               AS avg_purchase_days,
    CASE WHEN decil <= 2 THEN 'High value (top 20%)'
         WHEN decil <= 5 THEN 'Core (next 30%)'
         ELSE                 'Occasional (bottom 50%)' END        AS segment,
    CAST(CASE WHEN decil <= 2 THEN 1
              WHEN decil <= 5 THEN 2
              ELSE 3 END AS TINYINT)                               AS segment_order
INTO mart.agg_customer_decile
FROM deciles
GROUP BY decil;
GO
ALTER TABLE mart.agg_customer_decile ALTER COLUMN decile TINYINT NOT NULL;
GO   -- separate batch: SQL Server must see NOT NULL before creating the PK
ALTER TABLE mart.agg_customer_decile ADD CONSTRAINT pk_agg_customer_decile PRIMARY KEY (decile);
GO
SELECT * FROM mart.agg_customer_decile ORDER BY decile;
GO

/* ---------------------------------------------------------------------
   PART B2 — mart.agg_return_interval (page 4, bar chart)
   Per person: average days between distinct purchase days, then
   percentiles across people (each consumer counts once).
   Expected (4,999 consumers with 2+ purchase days):
     sort  label                 days
      1    25% return within      7.9
      2    Median customer       15.1
      3    75% return within     34.8
      4    90% return within     75.0
   --------------------------------------------------------------------- */
DROP TABLE IF EXISTS mart.agg_return_interval;
GO
WITH dias AS (
    SELECT DISTINCT response_id, order_date
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
),
intervalos AS (
    SELECT response_id,
           DATEDIFF(DAY, LAG(order_date) OVER (PARTITION BY response_id ORDER BY order_date),
                    order_date) AS dias_entre
    FROM dias
),
por_consumidor AS (
    SELECT response_id, AVG(1.0 * dias_entre) AS intervalo_promedio
    FROM intervalos
    WHERE dias_entre IS NOT NULL
    GROUP BY response_id
),
percentiles AS (
    SELECT DISTINCT
        COUNT(*) OVER ()                                                         AS n,
        PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY intervalo_promedio) OVER () AS p25,
        PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY intervalo_promedio) OVER () AS p50,
        PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY intervalo_promedio) OVER () AS p75,
        PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY intervalo_promedio) OVER () AS p90
    FROM por_consumidor
)
SELECT v.sort_order, v.label, CAST(v.days AS DECIMAL(6,1)) AS days, p.n AS consumers
INTO mart.agg_return_interval
FROM percentiles AS p
CROSS APPLY (VALUES (CAST(1 AS TINYINT), '25% return within', p.p25),
                    (CAST(2 AS TINYINT), 'Median customer',   p.p50),
                    (CAST(3 AS TINYINT), '75% return within', p.p75),
                    (CAST(4 AS TINYINT), '90% return within', p.p90)) AS v(sort_order, label, days);
GO
SELECT * FROM mart.agg_return_interval ORDER BY sort_order;
GO

/* ---------------------------------------------------------------------
   PART C — page 5 (Segments). Medians per person + the 30-person rule
   must be applied BEFORE Power BI, so these are pre-aggregated too.
   The age × category mix is NOT here: it is a simple share of spend,
   so it stays live in DAX and reacts to slicers.
   --------------------------------------------------------------------- */

-- C1. mart.agg_income : median spend per consumer by income (6 rows)
--     Expected: <$25k 3,098 · $25-50k 3,928 · $50-75k 5,053 · $75-100k 6,460
--               $100-150k 7,330 · $150k+ 9,703  (≈3.1x). APPROX median, as in Q6a.
DROP TABLE IF EXISTS mart.agg_income;
GO
WITH por_consumidor AS (
    SELECT response_id, SUM(line_spend) AS gasto
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
)
SELECT
    CAST(c.income_order AS TINYINT)                                    AS income_order,
    CHOOSE(c.income_order, '<$25k', '$25-50k', '$50-75k',
                           '$75-100k', '$100-150k', '$150k+')          AS income_label,
    COUNT(*)                                                           AS consumers,
    CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pc.gasto)
         AS DECIMAL(10,0))                                             AS median_spend
INTO mart.agg_income
FROM por_consumidor  AS pc
JOIN clean.consumers AS c ON c.response_id = pc.response_id
WHERE c.income_order < 99
GROUP BY c.income_order
HAVING COUNT(*) >= 30;
GO
SELECT * FROM mart.agg_income ORDER BY income_order;
GO

-- C2. mart.agg_income_household : income × household size, LONG format
--     (24 rows) so Power BI builds the matrix. Cells with < 30 people
--     keep median_spend = NULL (shown as blank): privacy rule.
--     Expected: $150k+ with 1 person = NULL; $150k+ with 4+ = 9,747.
DROP TABLE IF EXISTS mart.agg_income_household;
GO
WITH por_consumidor AS (
    SELECT response_id, SUM(line_spend) AS gasto
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
)
SELECT
    CAST(c.income_order AS TINYINT)                                    AS income_order,
    CHOOSE(c.income_order, '<$25k', '$25-50k', '$50-75k',
                           '$75-100k', '$100-150k', '$150k+')          AS income_label,
    CAST(c.household_size AS TINYINT)                                  AS household_order,
    CASE WHEN c.household_size >= 4 THEN '4+'
         ELSE CAST(c.household_size AS VARCHAR(2)) END                 AS household_label,
    COUNT(*)                                                           AS consumers,
    CASE WHEN COUNT(*) >= 30
         THEN CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pc.gasto)
                   AS DECIMAL(10,0)) END                               AS median_spend
INTO mart.agg_income_household
FROM por_consumidor  AS pc
JOIN clean.consumers AS c ON c.response_id = pc.response_id
WHERE c.income_order < 99
  AND c.household_size BETWEEN 1 AND 4
GROUP BY c.income_order, c.household_size;
GO
SELECT * FROM mart.agg_income_household ORDER BY income_order, household_order;
GO

-- C3. mart.agg_region : region by state of RESIDENCE (one per person)
--     Expected: South 1,883 · 37.3% · 5,035 | West 1,096 · 22.8% · 5,591
--               Midwest 1,117 · 21.5% · 5,060 | Northeast 916 · 18.4% · 5,177
DROP TABLE IF EXISTS mart.agg_region;
GO
WITH por_consumidor AS (
    SELECT response_id, SUM(line_spend) AS gasto
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
)
SELECT
    s.region,
    COUNT(*)                                                           AS consumers,
    CAST(SUM(pc.gasto) AS DECIMAL(14,2))                               AS spend,
    CAST(SUM(pc.gasto) / SUM(SUM(pc.gasto)) OVER () AS DECIMAL(6,4))   AS pct_spend,
    CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pc.gasto)
         AS DECIMAL(10,0))                                             AS median_spend
INTO mart.agg_region
FROM por_consumidor  AS pc
JOIN clean.consumers AS c ON c.response_id = pc.response_id
JOIN mart.dim_state  AS s ON s.state_name  = c.state_residence
GROUP BY s.region
HAVING COUNT(*) >= 30;
GO
SELECT * FROM mart.agg_region ORDER BY spend DESC;
GO
