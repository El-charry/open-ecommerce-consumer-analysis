/* =====================================================================
   02_quality_checks.sql
   Data-quality diagnosis on the staging layer.
   Nothing is deleted here: every query only measures a problem.
   ===================================================================== */
USE OpenEcommerce;
GO

-- 1. Validity (can it be converted?) and completeness (is it empty?) ----
--    TRY_CONVERT returns NULL instead of an error, so problems can be counted.
SELECT
    COUNT(*) AS filas,
    SUM(CASE WHEN TRY_CONVERT(date, order_date) IS NULL
             THEN 1 ELSE 0 END)                         AS fecha_invalida,     -- 0
    SUM(CASE WHEN TRY_CONVERT(decimal(10,2), price_per_unit) IS NULL
             THEN 1 ELSE 0 END)                         AS precio_invalido,    -- 0
    SUM(CASE WHEN TRY_CONVERT(decimal(10,2), quantity) IS NULL
             THEN 1 ELSE 0 END)                         AS cantidad_invalida,  -- 0
    SUM(CASE WHEN NULLIF(TRIM(shipping_state), '') IS NULL
             THEN 1 ELSE 0 END)                         AS estado_vacio,       -- 87,812
    SUM(CASE WHEN NULLIF(TRIM(title), '') IS NULL
             THEN 1 ELSE 0 END)                         AS titulo_vacio,       -- 89,740
    SUM(CASE WHEN NULLIF(TRIM(asin), '') IS NULL
             THEN 1 ELSE 0 END)                         AS asin_vacio,         -- 973
    SUM(CASE WHEN NULLIF(TRIM(category), '') IS NULL
             THEN 1 ELSE 0 END)                         AS categoria_vacia     -- 89,458
FROM stg.purchases;
GO

-- 2. Missing category by year ----------------------------------------
--    Finding: missingness falls from 10.4% (2018) to 1.3% (2022) and title is
--    missing in the same rows -> NOT missing at random (likely delisted products).
SELECT
    YEAR(TRY_CONVERT(date, order_date)) AS anio,
    COUNT(*)                            AS filas,
    CAST(100.0 * SUM(CASE WHEN NULLIF(TRIM(category), '') IS NULL THEN 1 ELSE 0 END)
         / COUNT(*) AS decimal(5,1))    AS pct_categoria_vacia,
    CAST(100.0 * SUM(CASE WHEN NULLIF(TRIM(category), '') IS NULL
                           AND NULLIF(TRIM(title), '') IS NULL THEN 1 ELSE 0 END)
         / COUNT(*) AS decimal(5,1))    AS pct_ambos_vacios
FROM stg.purchases
GROUP BY YEAR(TRY_CONVERT(date, order_date))
ORDER BY anio;
GO

-- 3. Exact duplicates (all 8 columns identical) - GROUP BY + HAVING ----
SELECT
    COUNT(*)       AS grupos_duplicados,      -- 6,875
    SUM(veces)     AS filas_en_esos_grupos,   -- 18,499
    SUM(veces - 1) AS filas_sobrantes         -- 11,624
FROM (
    SELECT order_date, price_per_unit, quantity, shipping_state,
           title, asin, category, response_id,
           COUNT(*) AS veces
    FROM stg.purchases
    GROUP BY order_date, price_per_unit, quantity, shipping_state,
             title, asin, category, response_id
    HAVING COUNT(*) > 1
) AS d;
GO

-- 4. Spend impact of duplicates - CTE + ROW_NUMBER --------------------
--    Result: 11,624 rows = USD 179,318 = 0.41% of USD 44,053,633 -> keep and flag.
WITH numerada AS (
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY order_date, price_per_unit, quantity, shipping_state,
                            title, asin, category, response_id
               ORDER BY (SELECT NULL)
           ) AS rn
    FROM stg.purchases
)
SELECT
    SUM(CASE WHEN rn > 1 THEN 1 ELSE 0 END) AS filas_sobrantes,
    SUM(CASE WHEN rn > 1
             THEN TRY_CONVERT(decimal(12,2), price_per_unit)
                * TRY_CONVERT(decimal(12,2), quantity) END) AS gasto_sobrante,
    SUM(TRY_CONVERT(decimal(12,2), price_per_unit)
      * TRY_CONVERT(decimal(12,2), quantity))           AS gasto_total
FROM numerada;
GO

-- 5. Which products are the duplicates? (53% are gift cards -> plausible repeat buys)
WITH numerada AS (
    SELECT *,
           ROW_NUMBER() OVER (
               PARTITION BY order_date, price_per_unit, quantity, shipping_state,
                            title, asin, category, response_id
               ORDER BY (SELECT NULL)
           ) AS rn
    FROM stg.purchases
)
SELECT TOP 10
    category,
    COUNT(*) AS filas_sobrantes
FROM numerada
WHERE rn > 1
GROUP BY category
ORDER BY filas_sobrantes DESC;
GO

-- 6. Gift cards: 36,753 rows, USD 1.19M (2.7% of spend).
--    Same money counted twice (buy the card, then spend it) -> flag and exclude.
--    [_] escapes the underscore, which is a wildcard in LIKE.
SELECT
    category,
    COUNT(*) AS filas,
    SUM(TRY_CONVERT(decimal(12,2), price_per_unit)
      * TRY_CONVERT(decimal(12,2), quantity)) AS gasto
FROM stg.purchases
WHERE category LIKE '%GIFT[_]CARD%'
GROUP BY category
ORDER BY gasto DESC;
GO

-- 7. Right-censoring at the end of the period -------------------------
--    Each participant exported on survey day (Nov 2022 - Mar 2023), so active
--    consumers drop from ~3,700 to 2,790 in Dec 2022. Analysis window: Jan 2018 - Oct 2022.
WITH f AS (
    SELECT TRY_CONVERT(date, order_date) AS fecha, response_id
    FROM stg.purchases
)
SELECT
    YEAR(fecha)                 AS anio,
    MONTH(fecha)                AS mes,
    COUNT(*)                    AS filas,
    COUNT(DISTINCT response_id) AS consumidores
FROM f
WHERE fecha >= '2022-06-01'
GROUP BY YEAR(fecha), MONTH(fecha)
ORDER BY anio, mes;
GO

-- 8. Price distribution - exact percentiles (slow: ~2.5 min, window functions)
--    Mean 22.66 > median 13.99 -> right-skewed. p99.9 = 559.99, max = 6,398.95.
WITH v AS (
    SELECT TRY_CONVERT(decimal(12,2), price_per_unit) AS precio
    FROM stg.purchases
)
SELECT DISTINCT
    AVG(precio) OVER ()                                            AS promedio,
    PERCENTILE_CONT(0.50)  WITHIN GROUP (ORDER BY precio) OVER () AS p50,
    PERCENTILE_CONT(0.90)  WITHIN GROUP (ORDER BY precio) OVER () AS p90,
    PERCENTILE_CONT(0.99)  WITHIN GROUP (ORDER BY precio) OVER () AS p99,
    PERCENTILE_CONT(0.999) WITHIN GROUP (ORDER BY precio) OVER () AS p999,
    MAX(precio) OVER ()                                            AS maximo
FROM v;
GO

-- 9. Same idea, approximate and fast (SQL Server 2022+).
--    p50 matches exactly (13.99); p99 = 153.59 vs exact 174.99 (error is in rank, not value).
SELECT
    APPROX_PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY TRY_CONVERT(decimal(12,2), price_per_unit)) AS p50,
    APPROX_PERCENTILE_CONT(0.99) WITHIN GROUP (ORDER BY TRY_CONVERT(decimal(12,2), price_per_unit)) AS p99
FROM stg.purchases;
GO

-- 10. Quantity distribution (bucketing with CASE + window over aggregate)
--     98.6% of lines have 1 or 2 units; 34 lines have more than 50.
WITH v AS (
    SELECT TRY_CONVERT(decimal(12,2), quantity) AS q
    FROM stg.purchases
)
SELECT
    CASE WHEN q = 1               THEN '1'
         WHEN q = 2               THEN '2'
         WHEN q BETWEEN 3  AND 5  THEN '3-5'
         WHEN q BETWEEN 6  AND 10 THEN '6-10'
         WHEN q BETWEEN 11 AND 50 THEN '11-50'
         ELSE '>50' END                                            AS rango,
    COUNT(*)                                                       AS filas,
    CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS decimal(6,2)) AS pct
FROM v
GROUP BY CASE WHEN q = 1               THEN '1'
              WHEN q = 2               THEN '2'
              WHEN q BETWEEN 3  AND 5  THEN '3-5'
              WHEN q BETWEEN 6  AND 10 THEN '6-10'
              WHEN q BETWEEN 11 AND 50 THEN '11-50'
              ELSE '>50' END
ORDER BY MIN(q);
GO

-- 11. What are the >50-unit lines? Plausible bulk buys (wall art, books, sheets),
--     USD 7,536 in total (0.017% of spend) -> keep.
SELECT
    category,
    COUNT(*)                                   AS filas,
    MAX(TRY_CONVERT(decimal(12,2), quantity))  AS cantidad_max,
    SUM(TRY_CONVERT(decimal(12,2), price_per_unit)
      * TRY_CONVERT(decimal(12,2), quantity))  AS gasto
FROM stg.purchases
WHERE TRY_CONVERT(decimal(12,2), quantity) > 50
GROUP BY category
ORDER BY filas DESC;
GO
