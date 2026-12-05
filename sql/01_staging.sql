/* =====================================================================
   01_staging.sql
   Open E-commerce 1.0 - Raw load into SQL Server (staging layer)
   Source: Harvard Dataverse, doi:10.7910/DVN/YGLYDY (CC0 1.0)
   Run ONCE. Files must be in C:\data\amazon\
   ===================================================================== */

-- 1. Database and staging schema --------------------------------------
CREATE DATABASE OpenEcommerce;
GO
USE OpenEcommerce;
GO
CREATE SCHEMA stg;
GO

-- 2. Raw purchases table (everything as text, same column order as CSV)
--    Text-only staging never fails on load; types are validated later.
CREATE TABLE stg.purchases (
    order_date      NVARCHAR(50),
    price_per_unit  NVARCHAR(50),
    quantity        NVARCHAR(50),
    shipping_state  NVARCHAR(50),
    title           NVARCHAR(MAX),
    asin            NVARCHAR(50),
    category        NVARCHAR(200),
    response_id     NVARCHAR(50)
);
GO

-- 3. Load purchases (LF line endings, UTF-8, quoted fields with commas)
BULK INSERT stg.purchases
FROM 'C:\data\amazon\amazon-purchases.csv'
WITH (
    FORMAT = 'CSV',
    FIRSTROW = 2,
    FIELDQUOTE = '"',
    FIELDTERMINATOR = ',',
    ROWTERMINATOR = '0x0a',
    CODEPAGE = '65001',
    TABLOCK
);
GO
-- Expected: (1850717 rows affected)

-- 4. Validate the load against known values ----------------------------
SELECT
    COUNT(*)                    AS filas,          -- 1,850,717
    COUNT(DISTINCT response_id) AS consumidores,   -- 5,027
    MIN(order_date)             AS primera_fecha,  -- 2018-01-01
    MAX(order_date)             AS ultima_fecha,   -- 2024-08-15
    MAX(LEN(response_id))       AS largo_max_id    -- 17 (no hidden characters)
FROM stg.purchases;
GO

-- 5. Raw survey table ---------------------------------------------------
--    All columns are loaded (staging = faithful copy of the source).
--    Sensitive and opinion columns are dropped later, in the clean layer.
CREATE TABLE stg.survey (
    response_id         NVARCHAR(50),
    age_group           NVARCHAR(100),
    hispanic            NVARCHAR(100),
    race                NVARCHAR(200),
    education           NVARCHAR(100),
    income              NVARCHAR(100),
    gender              NVARCHAR(100),
    sexual_orientation  NVARCHAR(100),
    state_residence     NVARCHAR(100),
    account_users       NVARCHAR(100),
    household_size      NVARCHAR(100),
    order_frequency     NVARCHAR(100),
    cigarettes          NVARCHAR(100),
    marijuana           NVARCHAR(100),
    alcohol             NVARCHAR(100),
    diabetes            NVARCHAR(100),
    wheelchair          NVARCHAR(100),
    life_changes        NVARCHAR(200),
    sell_your_data      NVARCHAR(100),
    sell_consumer_data  NVARCHAR(100),
    small_biz_use       NVARCHAR(100),
    census_use          NVARCHAR(100),
    research_society    NVARCHAR(100)
);
GO

BULK INSERT stg.survey
FROM 'C:\data\amazon\survey.csv'
WITH (
    FORMAT = 'CSV',
    FIRSTROW = 2,
    FIELDQUOTE = '"',
    FIELDTERMINATOR = ',',
    ROWTERMINATOR = '0x0a',
    CODEPAGE = '65001',
    TABLOCK
);
GO
-- Expected: (5027 rows affected)

-- 6. Index on the join key ---------------------------------------------
--    Without it, the orphan check below did not finish (heap table scans).
CREATE INDEX ix_purchases_response_id
    ON stg.purchases (response_id);
GO

-- 7. Validate the 1:N relationship (primary key candidate + orphans) ----
SELECT
    (SELECT COUNT(*) FROM stg.survey)                    AS encuestados,     -- 5,027
    (SELECT COUNT(DISTINCT response_id) FROM stg.survey) AS ids_unicos,      -- 5,027
    (SELECT COUNT(*)
       FROM stg.purchases AS p
      WHERE NOT EXISTS (SELECT 1 FROM stg.survey AS s
                         WHERE s.response_id = p.response_id)) AS compras_sin_encuesta,    -- 0
    (SELECT COUNT(*)
       FROM stg.survey AS s
      WHERE NOT EXISTS (SELECT 1 FROM stg.purchases AS p
                         WHERE p.response_id = s.response_id)) AS encuestados_sin_compras; -- 0
GO
