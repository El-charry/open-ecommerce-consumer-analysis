/* =====================================================================
   05_business_questions.sql
   Ten business questions on the star schema (mart layer).
   Default analysis base: in_analysis_window = 1 (Jan 2018 - Oct 2022)
                          and is_gift_card = 0 (avoid double counting).
   Expected values come from the run on 2026-11-28 and an independent check.
   ===================================================================== */
USE OpenEcommerce;
GO

-- 0. Star schema integrity: every fact row joins every dimension ----------
SELECT COUNT(*) AS filas, SUM(f.line_spend) AS gasto_total     -- 1,850,717 / 44,053,633.12
FROM mart.fact_purchases  AS f
JOIN mart.dim_date        AS d  ON d.date_key     = f.date_key
JOIN mart.dim_state       AS s  ON s.state_code   = f.state_code
JOIN mart.dim_category    AS c  ON c.category     = f.category
JOIN clean.consumers      AS cu ON cu.response_id = f.response_id;
GO

-- Q1. Year-over-year spend, equivalent periods (Jan-Oct) - LAG ----------
--     Spend doubled 2018->2021 (4.10M -> 8.64M), flat in 2022 (-0.2%).
--     Spend per active consumer +80%, active consumers +18%.
SELECT
    d.[year]                                              AS anio,
    COUNT(*)                                              AS lineas,
    SUM(f.line_spend)                                     AS gasto,
    COUNT(DISTINCT f.response_id)                         AS consumidores_activos,
    CAST(SUM(f.line_spend) / COUNT(DISTINCT f.response_id) AS decimal(10,2)) AS gasto_por_consumidor,
    CAST(100.0 * (SUM(f.line_spend) - LAG(SUM(f.line_spend)) OVER (ORDER BY d.[year]))
         / LAG(SUM(f.line_spend)) OVER (ORDER BY d.[year]) AS decimal(6,1))   AS var_pct_gasto
FROM mart.fact_purchases AS f
JOIN mart.dim_date       AS d ON d.date_key = f.date_key
WHERE f.is_gift_card = 0 AND d.[month] <= 10 AND d.[year] BETWEEN 2018 AND 2022
GROUP BY d.[year]
ORDER BY d.[year];
GO

-- Q2. Seasonality: share of each month within its year (2018-2021) -------
--     Nov + Dec = 22.4% of annual spend vs 16.7% if even. Feb lowest (6.5%).
WITH mensual AS (
    SELECT d.[year], d.[month], d.month_name, SUM(f.line_spend) AS gasto
    FROM mart.fact_purchases AS f
    JOIN mart.dim_date       AS d ON d.date_key = f.date_key
    WHERE f.is_gift_card = 0 AND d.[year] BETWEEN 2018 AND 2021
    GROUP BY d.[year], d.[month], d.month_name
),
pesos AS (
    SELECT *, 100.0 * gasto / SUM(gasto) OVER (PARTITION BY [year]) AS pct_del_anio
    FROM mensual
)
SELECT [month], month_name,
       CAST(AVG(pct_del_anio) AS decimal(5,1)) AS pct_promedio,
       CAST(MIN(pct_del_anio) AS decimal(5,1)) AS pct_minimo,
       CAST(MAX(pct_del_anio) AS decimal(5,1)) AS pct_maximo
FROM pesos
GROUP BY [month], month_name
ORDER BY [month];
GO

-- Q3. Macro categories: share, running total (Pareto) and penetration ----
--     Electronics 16.8%, Home 15.3%; 5 groups reach 71%; Pets: 62% penetration.
WITH gasto_cat AS (
    SELECT c.macro_category, SUM(f.line_spend) AS gasto, COUNT(DISTINCT f.response_id) AS consumidores
    FROM mart.fact_purchases AS f
    JOIN mart.dim_category   AS c ON c.category = f.category
    WHERE f.is_gift_card = 0 AND f.in_analysis_window = 1
    GROUP BY c.macro_category
)
SELECT macro_category, gasto,
       CAST(100.0 * gasto / SUM(gasto) OVER () AS decimal(5,1)) AS pct_gasto,
       CAST(100.0 * SUM(gasto) OVER (ORDER BY gasto DESC ROWS UNBOUNDED PRECEDING)
            / SUM(gasto) OVER () AS decimal(5,1))              AS pct_acumulado,
       consumidores,
       CAST(100.0 * consumidores / (SELECT COUNT(*) FROM clean.consumers) AS decimal(5,1)) AS pct_penetracion
FROM gasto_cat
ORDER BY gasto DESC;
GO

-- Q4a. Product concentration - NTILE(100) ---------------------------------
--      886,845 products; top 1% = 23% of spend, top 20% = 68%; 79.4% bought by one person.
WITH prod AS (
    SELECT asin, SUM(line_spend) AS gasto, COUNT(DISTINCT response_id) AS compradores
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1 AND asin IS NOT NULL
    GROUP BY asin
),
ranking AS (SELECT *, NTILE(100) OVER (ORDER BY gasto DESC) AS percentil FROM prod)
SELECT COUNT(*) AS productos,
       CAST(100.0 * SUM(CASE WHEN percentil = 1   THEN gasto END) / SUM(gasto) AS decimal(5,1)) AS top_1pct,
       CAST(100.0 * SUM(CASE WHEN percentil <= 10 THEN gasto END) / SUM(gasto) AS decimal(5,1)) AS top_10pct,
       CAST(100.0 * SUM(CASE WHEN percentil <= 20 THEN gasto END) / SUM(gasto) AS decimal(5,1)) AS top_20pct,
       CAST(100.0 * SUM(CASE WHEN compradores = 1 THEN 1 ELSE 0 END) / COUNT(*) AS decimal(5,1)) AS pct_un_solo_comprador
FROM ranking;
GO

-- Q4b. Top 10 products by distinct buyers (min 30 buyers, privacy rule) --
--      Aggregate numbers first, attach the long text later (CROSS APPLY + index on asin).
CREATE INDEX ix_purchases_asin ON clean.purchases (asin);   -- run once
GO
WITH top10 AS (
    SELECT TOP 10 asin, COUNT(DISTINCT response_id) AS compradores, COUNT(*) AS lineas, SUM(line_spend) AS gasto
    FROM clean.purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1 AND asin IS NOT NULL
    GROUP BY asin
    HAVING COUNT(DISTINCT response_id) >= 30
    ORDER BY compradores DESC
)
SELECT t.asin, x.titulo, t.compradores, t.lineas, t.gasto
FROM top10 AS t
CROSS APPLY (SELECT TOP 1 p.title AS titulo FROM clean.purchases AS p
             WHERE p.asin = t.asin AND p.title IS NOT NULL) AS x
ORDER BY t.compradores DESC;
GO

-- Q5. Region by RESIDENCE (one per person; 1,997 people ship to >1 region) --
--     Medians per consumer ~USD 5,000-5,600 in every region: geography barely matters.
WITH por_consumidor AS (
    SELECT response_id, SUM(line_spend) AS gasto
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
)
SELECT s.region,
       COUNT(*) AS consumidores,
       SUM(pc.gasto) AS gasto,
       CAST(100.0 * SUM(pc.gasto) / SUM(SUM(pc.gasto)) OVER () AS decimal(5,1)) AS pct_gasto,
       CAST(AVG(pc.gasto) AS decimal(10,2)) AS promedio_por_consumidor,
       CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pc.gasto) AS decimal(10,2)) AS mediana_por_consumidor
FROM por_consumidor  AS pc
JOIN clean.consumers AS c ON c.response_id = pc.response_id
JOIN mart.dim_state  AS s ON s.state_name  = c.state_residence
GROUP BY s.region
HAVING COUNT(*) >= 30
ORDER BY gasto DESC;
GO

-- Q6a. Income vs spend (and household size as suspected confounder) ------
--      Median spend 3,098 -> 9,703 (3.1x); household size 1.92 -> 2.89.
WITH por_consumidor AS (
    SELECT response_id, SUM(line_spend) AS gasto
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
)
SELECT c.income,
       COUNT(*) AS consumidores,
       CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY pc.gasto) AS decimal(10,0)) AS mediana_gasto,
       CAST(AVG(pc.gasto) AS decimal(10,0)) AS promedio_gasto,
       CAST(AVG(1.0 * c.household_size) AS decimal(4,2)) AS tamano_hogar_promedio
FROM por_consumidor  AS pc
JOIN clean.consumers AS c ON c.response_id = pc.response_id
GROUP BY c.income, c.income_order
HAVING COUNT(*) >= 30
ORDER BY c.income_order;
GO

-- Q6b. Stratification: income effect within each household size (pivot) --
--      Income effect holds in every column; household size barely matters at equal income.
WITH por_consumidor AS (
    SELECT response_id, SUM(line_spend) AS gasto
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
),
base AS (
    SELECT c.income, c.income_order, c.household_size, pc.gasto
    FROM por_consumidor  AS pc
    JOIN clean.consumers AS c ON c.response_id = pc.response_id
    WHERE c.income_order < 99
)
SELECT income,
    CASE WHEN SUM(CASE WHEN household_size = 1 THEN 1 ELSE 0 END) >= 30
         THEN CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY CASE WHEN household_size = 1 THEN gasto END) AS decimal(10,0)) END AS hogar_1,
    CASE WHEN SUM(CASE WHEN household_size = 2 THEN 1 ELSE 0 END) >= 30
         THEN CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY CASE WHEN household_size = 2 THEN gasto END) AS decimal(10,0)) END AS hogar_2,
    CASE WHEN SUM(CASE WHEN household_size = 3 THEN 1 ELSE 0 END) >= 30
         THEN CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY CASE WHEN household_size = 3 THEN gasto END) AS decimal(10,0)) END AS hogar_3,
    CASE WHEN SUM(CASE WHEN household_size = 4 THEN 1 ELSE 0 END) >= 30
         THEN CAST(APPROX_PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY CASE WHEN household_size = 4 THEN gasto END) AS decimal(10,0)) END AS hogar_4_o_mas
FROM base
GROUP BY income, income_order
ORDER BY income_order;
GO

-- Q7a. Days between purchase days - pooled (weighted toward heavy buyers) --
--      Median 4 days (describes the typical PURCHASE, not the typical person).
WITH dias AS (
    SELECT DISTINCT response_id, order_date
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
),
intervalos AS (
    SELECT response_id,
           DATEDIFF(DAY, LAG(order_date) OVER (PARTITION BY response_id ORDER BY order_date), order_date) AS dias_entre
    FROM dias
)
SELECT DISTINCT
    COUNT(*) OVER ()                                                      AS intervalos,
    AVG(1.0 * dias_entre) OVER ()                                         AS promedio,
    PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY dias_entre) OVER ()      AS p25,
    PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY dias_entre) OVER ()      AS mediana,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY dias_entre) OVER ()      AS p75,
    PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY dias_entre) OVER ()      AS p90
FROM intervalos
WHERE dias_entre IS NOT NULL;
GO

-- Q7b. Same, per person (each consumer counts once) --------------------
--      Median 15 days; p90 = 75 days (candidate inactivity threshold).
WITH dias AS (
    SELECT DISTINCT response_id, order_date
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
),
intervalos AS (
    SELECT response_id,
           DATEDIFF(DAY, LAG(order_date) OVER (PARTITION BY response_id ORDER BY order_date), order_date) AS dias_entre
    FROM dias
),
por_consumidor AS (
    SELECT response_id, AVG(1.0 * dias_entre) AS intervalo_promedio
    FROM intervalos WHERE dias_entre IS NOT NULL
    GROUP BY response_id
)
SELECT DISTINCT
    COUNT(*) OVER ()                                                             AS consumidores,
    PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY intervalo_promedio) OVER ()     AS p25,
    PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY intervalo_promedio) OVER ()     AS mediana,
    PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY intervalo_promedio) OVER ()     AS p75,
    PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY intervalo_promedio) OVER ()     AS p90
FROM por_consumidor;
GO

-- Q8. Customer concentration by spend decile ------------------------------
--     Top 10% = 36.6% of spend, top 20% = 55.7%, top 40% = 78.9%.
--     Min/max per decile are NOT shown (they would expose single individuals).
WITH por_consumidor AS (
    SELECT response_id, SUM(line_spend) AS gasto, COUNT(DISTINCT order_date) AS dias_compra
    FROM mart.fact_purchases
    WHERE is_gift_card = 0 AND in_analysis_window = 1
    GROUP BY response_id
),
deciles AS (SELECT *, NTILE(10) OVER (ORDER BY gasto DESC) AS decil FROM por_consumidor)
SELECT decil,
       COUNT(*) AS consumidores,
       CAST(100.0 * SUM(gasto) / SUM(SUM(gasto)) OVER () AS decimal(5,1)) AS pct_gasto,
       CAST(100.0 * SUM(SUM(gasto)) OVER (ORDER BY decil ROWS UNBOUNDED PRECEDING)
            / SUM(SUM(gasto)) OVER () AS decimal(5,1))                  AS pct_acumulado,
       CAST(AVG(gasto) AS decimal(10,0)) AS gasto_promedio,
       AVG(dias_compra) AS dias_compra_promedio
FROM deciles
GROUP BY decil
ORDER BY decil;
GO

-- Q9. Category mix by age group (pivot, each column sums to 100%) --------
--     Electronics and video games skew young; grocery grows with age; toys peak at 35-44.
WITH agg AS (
    SELECT dc.macro_category, c.age_order, SUM(f.line_spend) AS gasto
    FROM mart.fact_purchases AS f
    JOIN mart.dim_category   AS dc ON dc.category   = f.category
    JOIN clean.consumers     AS c  ON c.response_id = f.response_id
    WHERE f.is_gift_card = 0 AND f.in_analysis_window = 1
    GROUP BY dc.macro_category, c.age_order
),
pct AS (
    SELECT macro_category, age_order, 100.0 * gasto / SUM(gasto) OVER (PARTITION BY age_order) AS p
    FROM agg
)
SELECT macro_category,
    CAST(MAX(CASE WHEN age_order = 1 THEN p END) AS decimal(5,1)) AS [18-24],
    CAST(MAX(CASE WHEN age_order = 2 THEN p END) AS decimal(5,1)) AS [25-34],
    CAST(MAX(CASE WHEN age_order = 3 THEN p END) AS decimal(5,1)) AS [35-44],
    CAST(MAX(CASE WHEN age_order = 4 THEN p END) AS decimal(5,1)) AS [45-54],
    CAST(MAX(CASE WHEN age_order = 5 THEN p END) AS decimal(5,1)) AS [55-64],
    CAST(MAX(CASE WHEN age_order = 6 THEN p END) AS decimal(5,1)) AS [65+]
FROM pct
GROUP BY macro_category
ORDER BY macro_category;
GO

-- Q10. Category share before / during / after COVID ----------------------
--      Jan-Oct only in every period (post period has no Nov-Dec) and UNKNOWN excluded
--      (missingness falls over time). Changes in percentage POINTS.
--      Home +2.0 pp, Grocery +1.5 (kept growing), Clothing -1.1 (rebounded), Books -2.4, Electronics -2.0.
WITH agg AS (
    SELECT d.covid_period, dc.macro_category, SUM(f.line_spend) AS gasto
    FROM mart.fact_purchases AS f
    JOIN mart.dim_date       AS d  ON d.date_key  = f.date_key
    JOIN mart.dim_category   AS dc ON dc.category = f.category
    WHERE f.is_gift_card = 0 AND f.in_analysis_window = 1
      AND d.[month] <= 10 AND dc.macro_category <> 'Unknown'
    GROUP BY d.covid_period, dc.macro_category
),
pct AS (SELECT *, 100.0 * gasto / SUM(gasto) OVER (PARTITION BY covid_period) AS p FROM agg)
SELECT macro_category,
    CAST(MAX(CASE WHEN covid_period = 'Pre-COVID'  THEN p END) AS decimal(5,1)) AS pre_covid,
    CAST(MAX(CASE WHEN covid_period = 'COVID'      THEN p END) AS decimal(5,1)) AS covid,
    CAST(MAX(CASE WHEN covid_period = 'Post-COVID' THEN p END) AS decimal(5,1)) AS post_covid,
    CAST(MAX(CASE WHEN covid_period = 'COVID'      THEN p END)
       - MAX(CASE WHEN covid_period = 'Pre-COVID'  THEN p END) AS decimal(5,1)) AS cambio_covid_pp
FROM pct
GROUP BY macro_category
ORDER BY cambio_covid_pp DESC;
GO
