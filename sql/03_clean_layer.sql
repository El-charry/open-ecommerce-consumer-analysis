/* =====================================================================
   03_clean_layer.sql
   Clean layer: correct types, derived spend, quality flags, keys.
   Decisions applied (from 02_quality_checks.sql):
     - Missing category/state  -> 'UNKNOWN' (+ is_category_missing flag)
     - Exact duplicates        -> kept, flagged (0.41% of spend)
     - Gift cards              -> kept, flagged, excluded from spend by default
     - Dates after Mar-2023    -> flagged (18 rows)
     - Analysis window         -> Jan 2018 - Oct 2022 (right-censoring after)
     - Sensitive / opinion survey columns -> not copied to the clean layer
   ===================================================================== */
USE OpenEcommerce;
GO
CREATE SCHEMA clean;
GO

-- 1. clean.purchases ----------------------------------------------------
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
    IDENTITY(INT, 1, 1)                                         AS line_id,
    response_id,
    TRY_CONVERT(date, order_date)                               AS order_date,
    TRY_CONVERT(decimal(10,2), price_per_unit)                  AS price_per_unit,
    TRY_CONVERT(int, TRY_CONVERT(decimal(10,2), quantity))      AS quantity,
    COALESCE(NULLIF(TRIM(shipping_state), ''), 'UNKNOWN')       AS shipping_state,
    NULLIF(TRIM(asin), '')                                      AS asin,
    NULLIF(TRIM(title), '')                                     AS title,
    COALESCE(NULLIF(TRIM(category), ''), 'UNKNOWN')             AS category,
    CAST(TRY_CONVERT(decimal(10,2), price_per_unit)
       * TRY_CONVERT(decimal(10,2), quantity) AS decimal(12,2)) AS line_spend,
    CASE WHEN category LIKE '%GIFT[_]CARD%' THEN 1 ELSE 0 END   AS is_gift_card,
    CASE WHEN rn > 1 THEN 1 ELSE 0 END                          AS is_exact_duplicate,
    CASE WHEN NULLIF(TRIM(category), '') IS NULL
         THEN 1 ELSE 0 END                                      AS is_category_missing,
    CASE WHEN TRY_CONVERT(date, order_date) > '2023-03-31'
         THEN 1 ELSE 0 END                                      AS is_after_collection,
    CASE WHEN TRY_CONVERT(date, order_date)
              BETWEEN '2018-01-01' AND '2022-10-31'
         THEN 1 ELSE 0 END                                      AS in_analysis_window
INTO clean.purchases
FROM numerada;
GO
-- Expected: (1850717 rows affected)

-- 2. Validate against known totals --------------------------------------
SELECT
    COUNT(*)                 AS filas,              -- 1,850,717
    SUM(is_gift_card)        AS gift_cards,         -- 36,753
    SUM(is_exact_duplicate)  AS duplicados,         -- 11,624
    SUM(is_category_missing) AS categoria_vacia,    -- 89,458
    SUM(is_after_collection) AS fechas_imposibles,  -- 18
    SUM(in_analysis_window)  AS en_ventana,         -- 1,737,058
    SUM(line_spend)          AS gasto_total         -- 44,053,633.12
FROM clean.purchases;
GO

-- 3. Primary key (clustered) and indexes --------------------------------
ALTER TABLE clean.purchases
    ADD CONSTRAINT pk_purchases PRIMARY KEY CLUSTERED (line_id);
CREATE INDEX ix_purchases_response_id ON clean.purchases (response_id);
CREATE INDEX ix_purchases_order_date  ON clean.purchases (order_date);
GO

-- 4. clean.consumers (useful columns only + sort-order columns) ---------
SELECT
    TRIM(response_id) AS response_id,
    age_group,
    CASE age_group
        WHEN '18 - 24 years' THEN 1  WHEN '25 - 34 years' THEN 2
        WHEN '35 - 44 years' THEN 3  WHEN '45 - 54 years' THEN 4
        WHEN '55 - 64 years' THEN 5  WHEN '65 and older'  THEN 6
    END AS age_order,
    income,
    CASE income
        WHEN 'Less than $25,000'   THEN 1  WHEN '$25,000 - $49,999'   THEN 2
        WHEN '$50,000 - $74,999'   THEN 3  WHEN '$75,000 - $99,999'   THEN 4
        WHEN '$100,000 - $149,999' THEN 5  WHEN '$150,000 or more'    THEN 6
        WHEN 'Prefer not to say'   THEN 99
    END AS income_order,
    education,
    gender,
    hispanic,
    race,
    state_residence,
    CASE account_users          -- 4 means "4 or more"
        WHEN '1 (just me!)' THEN 1 WHEN '2' THEN 2 WHEN '3' THEN 3 WHEN '4+' THEN 4
    END AS account_users,
    CASE WHEN account_users = '1 (just me!)' THEN 0 ELSE 1 END AS is_shared_account,
    CASE household_size         -- 4 means "4 or more"
        WHEN '1 (just me!)' THEN 1 WHEN '2' THEN 2 WHEN '3' THEN 3 WHEN '4+' THEN 4
    END AS household_size,
    order_frequency,
    life_changes
INTO clean.consumers
FROM stg.survey;
GO
-- Expected: (5027 rows affected)

-- 5. Validate: a CASE returns NULL silently when a value is not mapped --
SELECT
    COUNT(*)                                                  AS filas,               -- 5,027
    COUNT(DISTINCT response_id)                               AS ids_unicos,          -- 5,027
    SUM(CASE WHEN age_order      IS NULL THEN 1 ELSE 0 END)   AS edad_sin_mapear,     -- 0
    SUM(CASE WHEN income_order   IS NULL THEN 1 ELSE 0 END)   AS ingreso_sin_mapear,  -- 0
    SUM(CASE WHEN account_users  IS NULL THEN 1 ELSE 0 END)   AS cuenta_sin_mapear,   -- 0
    SUM(CASE WHEN household_size IS NULL THEN 1 ELSE 0 END)   AS hogar_sin_mapear,    -- 0
    SUM(is_shared_account)                                    AS cuentas_compartidas  -- 1,481
FROM clean.consumers;
GO

-- 6. Keys: consumers (PK) 1 ---< N purchases (FK) ------------------------
ALTER TABLE clean.consumers
    ALTER COLUMN response_id NVARCHAR(50) NOT NULL;
GO
ALTER TABLE clean.consumers
    ADD CONSTRAINT pk_consumers PRIMARY KEY CLUSTERED (response_id);
GO
ALTER TABLE clean.purchases
    ADD CONSTRAINT fk_purchases_consumers
    FOREIGN KEY (response_id) REFERENCES clean.consumers (response_id);
GO

-- 7. Hidden gift cards: digital store-credit codes classified as video games.
--    Titles verified first (Xbox / PlayStation / Nintendo eShop / Roblox cards).
--    36,753 + 3,594 = 40,347 vs 40,368 reported in the paper (0.05% gap).
SELECT TOP 10 category, COUNT(*) AS filas, SUM(line_spend) AS gasto
FROM clean.purchases
WHERE is_gift_card = 0 AND title LIKE '%gift card%'
GROUP BY category
ORDER BY filas DESC;
GO

BEGIN TRANSACTION;
UPDATE clean.purchases
SET    is_gift_card = 1
WHERE  is_gift_card = 0
  AND  title LIKE '%gift card%'
  AND  category IN ('DOWNLOADABLE_VIDEO_GAME', 'Ecard Gift Certificate');
-- Expected: (3594 rows affected)
SELECT SUM(is_gift_card) AS total_gift_cards FROM clean.purchases;  -- 40,347
COMMIT;   -- run only if the check matches; otherwise ROLLBACK;
GO

-- 8. Recover missing categories from the same ASIN (most frequent category).
--    Only 3,188 of 89,458 rows (3.6%) are recoverable -> supports the
--    "delisted products" hypothesis. Imputed values are flagged, never mixed silently.
ALTER TABLE clean.purchases
    ADD is_category_imputed TINYINT NOT NULL
        CONSTRAINT df_purchases_imputed DEFAULT 0;
GO

BEGIN TRANSACTION;
WITH conocidas AS (
    SELECT asin, category,
           ROW_NUMBER() OVER (PARTITION BY asin
                              ORDER BY COUNT(*) DESC, category) AS rn
    FROM clean.purchases
    WHERE is_category_missing = 0 AND asin IS NOT NULL
    GROUP BY asin, category
)
UPDATE p
SET    p.category            = c.category,
       p.is_category_imputed = 1
FROM   clean.purchases AS p
JOIN   conocidas       AS c
  ON   c.asin = p.asin AND c.rn = 1
WHERE  p.is_category_missing = 1;
-- Expected: (3188 rows affected)
SELECT SUM(is_category_imputed)                              AS imputadas,       -- 3,188
       SUM(CASE WHEN category = 'UNKNOWN' THEN 1 ELSE 0 END) AS siguen_unknown   -- 86,270
FROM clean.purchases;
COMMIT;   -- run only if the check matches; otherwise ROLLBACK;
GO
