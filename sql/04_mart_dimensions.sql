/* =====================================================================
   04_mart_dimensions.sql
   Star-schema dimensions in the mart layer.
   ALWAYS start with USE: steps 35-38 were first run in master by mistake.
   ===================================================================== */
USE OpenEcommerce;
GO
CREATE SCHEMA mart;
GO

-- 1. dim_date: one row per day, 2018-01-01 .. 2024-12-31 ------------------
--    covid_period is an analytical assumption: COVID = Mar 2020 - Dec 2021.
SELECT
    YEAR(d) * 10000 + MONTH(d) * 100 + DAY(d)         AS date_key,
    d                                                  AS [date],
    YEAR(d)                                            AS [year],
    DATEPART(QUARTER, d)                               AS [quarter],
    MONTH(d)                                           AS [month],
    FORMAT(d, 'MMM', 'en-US')                          AS month_name,
    FORMAT(d, 'yyyy-MM')                               AS year_month,
    ((DATEPART(WEEKDAY, d) + @@DATEFIRST - 2) % 7) + 1 AS weekday_num,   -- Monday = 1
    FORMAT(d, 'ddd', 'en-US')                          AS weekday_name,
    CASE WHEN d <  '2020-03-01' THEN 'Pre-COVID'
         WHEN d <  '2022-01-01' THEN 'COVID'
         ELSE 'Post-COVID' END                         AS covid_period,
    CASE WHEN d BETWEEN '2018-01-01' AND '2022-10-31'
         THEN 1 ELSE 0 END                             AS in_analysis_window
INTO mart.dim_date
FROM (
    SELECT DATEADD(DAY, value, CAST('2018-01-01' AS date)) AS d
    FROM GENERATE_SERIES(0, DATEDIFF(DAY, '2018-01-01', '2024-12-31'))
) AS dias;
GO

SELECT COUNT(*) AS dias, COUNT(DISTINCT date_key) AS llaves_unicas,   -- 2,557 / 2,557
       MIN([date]) AS primer_dia, MAX([date]) AS ultimo_dia,          -- 2018-01-01 / 2024-12-31
       SUM(in_analysis_window) AS dias_en_ventana                     -- 1,765
FROM mart.dim_date;
GO

ALTER TABLE mart.dim_date ALTER COLUMN date_key INT NOT NULL;
GO
ALTER TABLE mart.dim_date ADD CONSTRAINT pk_dim_date PRIMARY KEY CLUSTERED (date_key);
GO

-- 2. dim_state: code -> name -> US Census region ---------------------------
CREATE TABLE mart.dim_state (
    state_code  CHAR(7)       NOT NULL PRIMARY KEY,
    state_name  NVARCHAR(50)  NOT NULL,
    region      NVARCHAR(20)  NOT NULL
);
GO
INSERT INTO mart.dim_state (state_code, state_name, region) VALUES
 ('CT','Connecticut','Northeast'),('ME','Maine','Northeast'),('MA','Massachusetts','Northeast'),
 ('NH','New Hampshire','Northeast'),('RI','Rhode Island','Northeast'),('VT','Vermont','Northeast'),
 ('NJ','New Jersey','Northeast'),('NY','New York','Northeast'),('PA','Pennsylvania','Northeast'),
 ('IL','Illinois','Midwest'),('IN','Indiana','Midwest'),('MI','Michigan','Midwest'),
 ('OH','Ohio','Midwest'),('WI','Wisconsin','Midwest'),('IA','Iowa','Midwest'),
 ('KS','Kansas','Midwest'),('MN','Minnesota','Midwest'),('MO','Missouri','Midwest'),
 ('NE','Nebraska','Midwest'),('ND','North Dakota','Midwest'),('SD','South Dakota','Midwest'),
 ('DE','Delaware','South'),('DC','District of Columbia','South'),('FL','Florida','South'),
 ('GA','Georgia','South'),('MD','Maryland','South'),('NC','North Carolina','South'),
 ('SC','South Carolina','South'),('VA','Virginia','South'),('WV','West Virginia','South'),
 ('AL','Alabama','South'),('KY','Kentucky','South'),('MS','Mississippi','South'),
 ('TN','Tennessee','South'),('AR','Arkansas','South'),('LA','Louisiana','South'),
 ('OK','Oklahoma','South'),('TX','Texas','South'),
 ('AZ','Arizona','West'),('CO','Colorado','West'),('ID','Idaho','West'),
 ('MT','Montana','West'),('NV','Nevada','West'),('NM','New Mexico','West'),
 ('UT','Utah','West'),('WY','Wyoming','West'),('AK','Alaska','West'),
 ('CA','California','West'),('HI','Hawaii','West'),('OR','Oregon','West'),
 ('WA','Washington','West'),
 ('PR','Puerto Rico','Territory'),
 ('UNKNOWN','Unknown','Unknown');
GO
-- Expected: (53 rows affected)

-- Orphan check (LEFT JOIN + IS NULL): every fact state must exist in the dimension.
SELECT p.shipping_state, COUNT(*) AS filas
FROM clean.purchases AS p
LEFT JOIN mart.dim_state AS s ON s.state_code = p.shipping_state
WHERE s.state_code IS NULL
GROUP BY p.shipping_state;
-- Expected: no rows
GO

-- 3. dim_category: Amazon category -> macro category -------------------------
--    1,872 categories (incl. UNKNOWN) are too granular for a dashboard.
--    Rule-based grouping (our own, documented assumption). The FIRST matching
--    WHEN wins, so order matters. Bugs found while testing: '%HAIR%' caught CHAIR,
--    '%TABLET%' caught TABLETOP_GAME, '%BOOK%' caught NOTEBOOK_COMPUTER. About 18% of spend stays in 'Other' (long tail of ~1,000 small categories).
--    Note: '_' is a single-character wildcard in LIKE; patterns were tested on the data.
SELECT
    c AS category,
        CASE
         WHEN c = 'UNKNOWN' THEN 'Unknown'
         WHEN c LIKE '%GIFT_CARD%' OR c = 'Ecard Gift Certificate' THEN 'Gift cards'
         WHEN c LIKE '%VIDEO_GAME%' THEN 'Video games'
         WHEN c LIKE 'ABIS_%' OR c LIKE '%MOVIE%' OR c LIKE '%TV_SERIES%' OR c LIKE 'MUSIC%' OR c IN ('BOOK','BOOKS_1973_AND_LATER','MAGAZINES','STREAMING_MUSIC_SUBSCRIPTION') THEN 'Books & media'
         WHEN c LIKE 'PET_%' OR c LIKE 'ANIMAL_%' THEN 'Pets'
         WHEN c LIKE '%SUPPLEMENT%' OR c IN ('VITAMIN','MEDICATION','BEAUTY','INCONTINENCE_PROTECTOR','MASSAGER','BODY_POSITIONER')
           OR c LIKE 'HEALTH_%' OR c LIKE '%SKIN_%' OR c LIKE 'HAIR%' OR c LIKE '%SHAMPOO%' OR c LIKE 'SHAVING%' OR c LIKE 'TOOTH%'
           OR c LIKE '%MAKEUP%' OR c LIKE 'LIP%' OR c LIKE '%NAIL%' OR c LIKE '%DEODORANT%' OR c LIKE '%FRAGRANCE%' OR c LIKE 'BABY_%' OR c LIKE '%DIAPER%' OR c LIKE '%INFANT%' OR c LIKE '%TODDLER%' OR c LIKE '%MASK%' OR c LIKE '%BRACE' OR c LIKE '%SHAVER%' OR c LIKE '%MEDICAL%' OR c LIKE '%THERMOMETER%' OR c LIKE '%CONTACT_LENS%' OR c LIKE '%BANDAGE%' OR c LIKE 'SEXUAL%' OR c IN ('CONDITIONER','WIG','WEIGH_SCALE','PERSONAL_CARE_APPLIANCE','COSMETIC_CASE','EYEWEAR') THEN 'Health, beauty & baby'
         WHEN c IN ('SHIRT','PANTS','DRESS','SHOES','BOOT','SOCKS','BRA','COAT','SHORTS','UNDERPANTS','SWIMWEAR','SANDAL','SWEATSHIRT','SWEATER','HAT','BACKPACK','HANDBAG','NECKLACE','EARRING','BRACELET','RING','WALLET','LEGGINGS','SKIRT','SUIT','VEST','PAJAMAS','ROBE','SCARF','GLOVES','BELT','SLIPPER','OVERALLS','BLAZER','TIGHTS','SWEATPANTS','UNDERSHIRT','SNEAKER','JACKET','WATCH','SUNGLASSES','TECHNICAL_SPORT_SHOE','APPAREL','LUGGAGE')
           OR c LIKE '%SHOE%' OR c LIKE '%JEWELRY%' OR c LIKE '%JACKET%' OR c LIKE '%WATCH%' OR c LIKE '%SUITCASE%' THEN 'Clothing, shoes & accessories'
         WHEN c IN ('COFFEE','DRINK_FLAVORED','GROCERY','FOOD','SNACK_FOOD_BAR','TEA','TOILET_PAPER','CLEANING_AGENT','LAUNDRY_DETERGENT','WASTE_BAG','WATER','CANDY','CEREAL','NUT_SEED','SAUCE','SPICE','HERB','CONDIMENT','PASTA','SNACK_CHIP_AND_CRISP','COOKIE','CHOCOLATE_CANDY','BREAD','HONEY','JUICE_AND_JUICE_DRINK','BEVERAGE','SUGAR_CANDY','PAPER_TOWEL','TISSUE','DISHWASHER_DETERGENT','FABRIC_SOFTENER','AIR_FRESHENER','SEASONING','PROTEIN_BAR')
           OR c LIKE '%SNACK%' OR c LIKE '%BEVERAGE%' OR c LIKE '%CANDY%' OR c LIKE '%DETERGENT%' OR c IN ('NUT_AND_SEED','MEAT','PROTEIN_DRINK','DAIRY_BASED_CHEESE','FRUIT','VEGETABLE','EGG','SEAFOOD','SOUP','BAKING_MIX','COOKING_OIL','PEST_CONTROL_DEVICE','DISHWASHING_SPONGE') OR c LIKE '%MEAL%' OR c LIKE '%SAUCE%' THEN 'Grocery & household supplies'
         WHEN c LIKE '%TOY%' OR c LIKE '%COSTUME%' OR c LIKE '%DOLL%' OR c LIKE '%PUZZLE%' OR c = 'TABLETOP_GAME' OR c LIKE '%GAME%' THEN 'Toys & games'
         WHEN c LIKE '%COMPUTER%' OR c LIKE '%PHONE%' OR c LIKE '%TABLET_COMPUTER%' OR c = 'AMAZON_TABLET' OR c LIKE '%CABLE%' OR c LIKE '%CAMERA%' OR c LIKE '%PRINTER%'
           OR c LIKE '%MEMORY%' OR c LIKE 'DIGITAL_DEVICE%' OR c LIKE '%ELECTRONIC%' OR c LIKE '%PROCESSOR%'
           OR c LIKE '%STREAMING%' OR c LIKE '%BOOK_READER%' OR c LIKE '%DISPLAY%' OR c IN ('POWER_STRIP','POWER_BANK') OR c LIKE '%AUDIO%' OR c LIKE '%VIDEO%' OR c LIKE '%CAMCORDER%' OR c LIKE '%ROUTER%' OR c LIKE '%SMART%' OR c IN ('MONITOR','TELEVISION','SPEAKERS','CHARGING_ADAPTER','BATTERY','KEYBOARDS','INPUT_MOUSE','NETWORKING_ROUTER','VIDEO_CARD','VDO_DEVICES','SCREEN_PROTECTOR','PORTABLE_ELECTRONIC_DEVICE_COVER','HEADPHONES','MICROPHONE','POWER_BANK','FLASH_MEMORY','SECURITY_CAMERA','STREAMING_MEDIA_PLAYER','REMOTE_CONTROL','ELECTRONIC_COMPONENT','MOTHERBOARD','POWER_SUPPLY','COMPUTER_COMPONENT','WEARABLE_COMPUTER','NETWORKING_DEVICE','USB_HUB','PROJECTOR','VIDEO_PROJECTOR','AUDIO_OR_VIDEO','HOME_THEATER','SOUND_BAR')
           THEN 'Electronics & computers'
         WHEN c LIKE 'BED_%' OR c LIKE 'MATTRESS%' OR c LIKE 'LIGHT_%' OR c LIKE '%LAMP%' OR c LIKE '%KITCHEN%' OR c LIKE '%COOKWARE%' OR c LIKE 'DISHWARE%'
           OR c LIKE '%VACUUM%' OR c LIKE '%AIR_CONDITIONER%' OR c LIKE '%FRAME%' OR c LIKE '%FIGURINE%' OR c LIKE '%COOKER%' OR c LIKE '%BLENDER%' OR c LIKE 'HARDWARE%' OR c LIKE '%PLANT%' OR c LIKE '%GARDEN%' OR c LIKE '%DECOR%' OR c LIKE '%CANDLE%' OR c LIKE '%VASE%' OR c LIKE '%LOCK%' OR c LIKE '%FAUCET%' OR c LIKE '%SINK%' OR c LIKE '%BATH%' OR c LIKE '%SHOWER%' OR c LIKE '%LINEN%' OR c LIKE '%QUILT%' OR c LIKE '%OVEN%' OR c LIKE '%MIXER%' OR c LIKE '%FRYER%' OR c LIKE '%GRILL%' OR c LIKE '%PAN' OR c LIKE '%MAT' OR c LIKE '%FILTER%' OR c LIKE '%FURNITURE%' OR c LIKE '%STORAGE%' OR c LIKE '%CONTAINER%' OR c LIKE '%CURTAIN%'
           OR c IN ('CHAIR','BLANKET','RUG','SHELF','DESK','TABLE','STRING_LIGHT','HOME','PILLOW','DRINKING_CUP','COFFEE_MAKER','AIR_PURIFIER','ELECTRIC_FAN','OUTDOOR_LIVING','CADDY','SOFA','TOWEL','CABINET','MIRROR','CLOCK','HUMIDIFIER','HEATER','BOTTLE','WALL_ART','PLANTER','DOORMAT','SHEET','FLAT_SHEET','COMFORTER','THROW_PILLOW','BASKET','LUNCHBOX','BLENDER','MICROWAVE_OVEN','TOASTER','KETTLE','POT','SKILLET','UTENSIL','CUTTING_BOARD','KNIFE','DECORATIVE_ACCENT','HOME_BED_AND_BATH','SHOWER_CURTAIN','HANGER')
           THEN 'Home, kitchen & furniture'
         WHEN c IN ('SPORTING_GOODS','TOOLS','EXERCISE_EQUIPMENT','BICYCLE','CAMPING_GEAR','FISHING_EQUIPMENT','HAND_TOOLS','POWER_TOOLS','OFFICE_PRODUCTS','WRITING_INSTRUMENT')
           OR c LIKE 'AUTO_%' OR c LIKE '%TOOL%' OR c LIKE '%OFFICE%' OR c LIKE '%SPORT%' OR c LIKE '%FITNESS%' OR c LIKE '%PAPER%' OR c LIKE 'ART_%' OR c LIKE '%CRAFT%' OR c LIKE '%ADHESIVE%' OR c LIKE '%PAINT%' OR c LIKE '%PEN' OR c LIKE '%STICKER%' OR c LIKE '%RECREATION%' OR c LIKE '%BICYCLE%' OR c LIKE '%TREADMILL%' OR c LIKE '%EXERCISE%' OR c LIKE '%CAMPING%' OR c LIKE '%VEHICLE%' OR c LIKE '%TIRE%' OR c LIKE '%SEWING%' OR c LIKE '%YARN%' OR c LIKE '%FABRIC%' OR c LIKE '%LABEL%' OR c LIKE '%NOTEBOOK%' OR c IN ('BLANK_BOOK','BOOKMARK','BOOK_COVER','PLANNER') OR c LIKE '%ENVELOPE%' THEN 'Sports, DIY, office & auto'
         ELSE 'Other'
        END AS macro_category
INTO mart.dim_category
FROM (SELECT DISTINCT category AS c FROM clean.purchases) AS cats;
GO
-- Expected: (1869 rows affected) - SQL Server's default collation is case-insensitive,
--   so GROCERY/Grocery, KITCHEN/Kitchen and APPAREL/Apparel merge into one row each.

ALTER TABLE mart.dim_category ALTER COLUMN category NVARCHAR(200) NOT NULL;
GO
ALTER TABLE mart.dim_category ADD CONSTRAINT pk_dim_category PRIMARY KEY CLUSTERED (category);
GO

-- Validation: categories per macro group (expected 13 groups, 1,005 categories in 'Other' with a case-insensitive collation)
SELECT macro_category, COUNT(*) AS categorias
FROM mart.dim_category
GROUP BY macro_category
ORDER BY categorias DESC;
GO

-- 4. Fact view: star-schema center (no data copied; title left out) -------
CREATE VIEW mart.fact_purchases AS
SELECT
    p.line_id,
    p.response_id,
    YEAR(p.order_date) * 10000 + MONTH(p.order_date) * 100 + DAY(p.order_date) AS date_key,
    p.order_date,
    CAST(p.shipping_state AS CHAR(7)) AS state_code,
    p.category,
    p.asin,
    p.quantity,
    p.price_per_unit,
    p.line_spend,
    p.is_gift_card,
    p.is_exact_duplicate,
    p.is_category_missing,
    p.is_category_imputed,
    p.is_after_collection,
    p.in_analysis_window
FROM clean.purchases AS p;
GO
