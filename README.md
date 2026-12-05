# Amazon Consumer Behavior, 2018–2022 — SQL Server + Power BI

*[Leer en español](#español)*

Analysis of **1.85 million Amazon purchase lines** donated by **5,027 US consumers** (Open E-commerce 1.0, Harvard Dataverse). Data cleaned and modeled in **SQL Server** (staging → clean → star schema), analyzed with **T-SQL**, and presented in a 5-page **Power BI** dashboard.

**Main finding:** growth came from intensity, not acquisition. Spend per consumer rose **+78%** while active consumers grew only **+18%** (Jan–Oct 2018 vs Jan–Oct 2022), and the top 20% of customers generate **56%** of spend.

![Overview](images/01_overview.png)

## Key findings

| # | Finding | So what |
|---|---|---|
| 1 | **Growth came from spending more per person.** Spend per consumer +78%, active consumers +18% (Jan–Oct, 2018→2022). Spend flattened in 2022 (−0.2%). | Retention and frequency matter more than acquisition. *Caveat: same panel every year, so part of it may be life-cycle.* |
| 2 | **Spend is concentrated, and frequency is the driver.** Top 10% of customers = 36.6% of spend, top 20% = 55.7%. Decile 1 bought on 467 distinct days vs 11 for decile 10. | Loyalty for the top 20%; nudge the next 30% toward more frequent purchases. |
| 3 | **The typical customer returns every 15 days** (per person; 90% return within 75 days). Counting all intervals gives 4 days, because heavy buyers contribute more intervals. | A reactivation trigger at ~75 days without a purchase *(hypothesis, to be A/B tested)*. |
| 4 | **Income is the strongest driver; geography is not.** Median spend rises 3.1× from the lowest to the highest income band, and the effect holds within every household size. Regional medians only range $5.0k–$5.6k. | Segment by purchasing power, not by region. *Association, not causation.* |
| 5 | **Q4 peak and a very long tail.** Nov + Dec = 22.4% of annual spend (even split = 16.7%). The top 1% of products = 23% of spend; 79.4% of products were bought by a single person. | Focus Q4 inventory and budget on head products. |

## Dashboard

| Page | Question it answers |
|---|---|
| ![Overview](images/01_overview.png) | **Overview** — how big is the business and how did it evolve? |
| ![Trends](images/02_trends.png) | **Trends** — seasonality, and where growth came from |
| ![Products](images/03_products.png) | **Products** — concentration, top products, category penetration |
| ![Customers](images/04_customers.png) | **Customers** — spend deciles and return interval |
| ![Segments](images/05_segments.png) | **Segments** — income (stratified), regions, category mix by age |

Full dashboard as PDF: [`powerbi/OpenEcommerce_Dashboard.pdf`](powerbi/OpenEcommerce_Dashboard.pdf)

## How it was built

```
Raw CSV ──BULK INSERT──► stg (text, as-is)
                          │  quality checks: duplicates, gift cards, missing categories, impossible dates
                          ▼
                        clean (typed, flagged, imputed category by ASIN)
                          │
                          ▼
                        mart (star schema: fact_purchases + dim_date, dim_state, dim_category, dim_product, consumers)
                          │  + pre-aggregated tables for per-person metrics (deciles, medians, percentiles)
                          ▼
                        Power BI (Import mode, measures table, synced slicers)
```

Design decisions worth noting:
- **Gift cards excluded** from spend (40,347 lines): they are money stored, not goods bought, and would double count.
- **Equivalent periods (Jan–Oct)** for year-over-year comparisons: data thins out after October 2022 (right-censoring), so 2022 has no complete Nov–Dec.
- **Region by state of residence**, not shipping state: 1,997 people ship to more than one region.
- **Per-person metrics in SQL** (deciles, medians, percentiles): Power BI receives only summary rows, which keeps the model light and keeps individual-level results out of the report.
- **Privacy rule:** every group shown has at least 30 people; no IDs and no per-decile min/max.
- **Every number in the dashboard was reconciled against SQL.** A 0.1-point gap in one card revealed blank product codes competing in a Top-N ranking; they were filtered out.

## Repository structure

```
sql/01_staging.sql              database, staging tables, BULK INSERT
sql/02_quality_checks.sql       data quality diagnosis
sql/03_clean_layer.sql          typed clean layer, flags, gift cards, category imputation
sql/04_mart_dimensions.sql      star schema (dimensions + fact view)
sql/05_business_questions.sql   10 business questions (CTEs, window functions, percentiles)
sql/06_powerbi_support.sql      dim_product + pre-aggregated tables for the dashboard
powerbi/                        dashboard PDF + theme JSON
images/                         dashboard screenshots
docs/data_dictionary_es.md      data dictionary (Spanish)
```

## Reproduce

1. Download `amazon-purchases.csv` and `survey.csv` from [Harvard Dataverse, doi:10.7910/DVN/YGLYDY](https://doi.org/10.7910/DVN/YGLYDY) into `C:\data\amazon\` (or edit the paths in `01_staging.sql`).
2. In SSMS, run `sql/01` → `06` in order (SQL Server 2022+; `GENERATE_SERIES` and `APPROX_PERCENTILE_CONT` are used).
3. In Power BI Desktop, connect to the `OpenEcommerce` database (Import mode) and apply `powerbi/OpenEcommerce_theme.json`.

The `.pbix` file is not published because it contains row-level survey data.

## Limitations

- **Voluntary sample** of US Amazon users who donated their data: not representative of the US population.
- **Associations, not causal claims.**
- **Nominal USD**, not inflation-adjusted; part of the 2021–2022 growth is price.
- **Incomplete categories:** "Other" + "Unknown" ≈ 24% of spend (Amazon uses two taxonomies; rules map 1,869 raw categories into 13 groups).
- **Right-censored** after October 2022; medians use `APPROX_PERCENTILE_CONT`.

**Data:** Berke, A. et al., *Open e-commerce 1.0*, Harvard Dataverse, [doi:10.7910/DVN/YGLYDY](https://doi.org/10.7910/DVN/YGLYDY), CC0 1.0. Used for research only, with no attempt to re-identify participants.
**Tools:** SQL Server 2025 (T-SQL, SSMS), Power BI Desktop (DAX).

---

## Español

Análisis de **1,85 millones de líneas de compra en Amazon** donadas por **5.027 consumidores de EE. UU.** (Open E-commerce 1.0). Limpieza y modelado en **SQL Server** (staging → clean → modelo estrella), análisis en **T-SQL** y dashboard de 5 páginas en **Power BI**.

**Hallazgos:**
1. El crecimiento vino de **comprar más por persona** (+78%), no de más clientes (+18%), comparando ene–oct 2018 con ene–oct 2022. En 2022 el gasto se estancó (−0,2%).
2. El **top 20%** de los clientes genera el **55,7%** del gasto, y la diferencia es la **frecuencia**: 467 días de compra en el decil 1 frente a 11 en el decil 10.
3. El cliente típico **vuelve cada 15 días**, y el 90% vuelve antes de 75 días. Eso sirve como umbral para una alerta de reactivación (hipótesis).
4. El **ingreso** es el factor más fuerte (3,1×) y se mantiene en cada tamaño de hogar. La región casi no diferencia.
5. **Nov + dic = 22,4%** del gasto anual; el 1% de los productos concentra el 23% del gasto y el 79,4% de los productos los compró una sola persona.

**Decisiones clave:** se excluyen las gift cards, se comparan periodos equivalentes (ene–oct), la región se toma por residencia, las métricas por persona se calculan en SQL, se exige un mínimo de 30 personas por grupo y cada número del dashboard se cuadró contra SQL.

**Limitaciones:** muestra voluntaria no representativa, asociaciones y no causas, USD nominales, ~24% del gasto en categorías "Other/Unknown" y datos cortados en oct-2022.

**Cómo reproducir:** descargar los CSV de Harvard Dataverse en `C:\data\amazon\`, ejecutar `sql/01` → `06` en SSMS y conectar Power BI a la base `OpenEcommerce`.
