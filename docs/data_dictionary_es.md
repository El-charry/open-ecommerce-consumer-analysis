# Diccionario de datos — Open E-commerce 1.0

Archivos inspeccionados (copia entregada por Diego, 27-nov-2026): `amazon-purchases.csv` (313 MB), `survey.csv` (1,3 MB), `fields.csv` (2,5 KB).
Fuente: Harvard Dataverse, DOI 10.7910/DVN/YGLYDY · Licencia CC0 1.0 · Uso solo para investigación, sin reidentificar participantes.
Todo lo de abajo viene de inspeccionar los archivos. Las cifras son conteos descriptivos, no conclusiones.

## 1. `amazon-purchases.csv` — 1.850.717 filas, 8 columnas

Granularidad observada: **una fila = una línea de producto comprada por un usuario en una fecha**. No existe columna de ID de pedido.

| Columna | Clase | Significado | Tipo | Ejemplo | Valores / rango observado | Utilidad | Calidad |
|---|---|---|---|---|---|---|---|
| Order Date | Temporal | Fecha del pedido | Fecha | 2018-12-04 | 2018-01-01 a 2024-08-15. 2018–2022 concentran el 97,8%; 2023 llega hasta marzo (39.923 filas) salvo 17 filas sueltas (mayo–sep 2023) y 1 fila de 2024 | Tendencias, estacionalidad, calendario | Filas posteriores a mar-2023 (fin de la recolección): sospechosas. Sin hora |
| Purchase Price Per Unit | Transaccional | Precio por unidad (USD, supuesto; el archivo no lo declara) | Decimal | 7.98 | 0,01 a 6.398,95; mediana 13,99; p99 174,99 | Gasto = precio × cantidad | Cola larga. No se sabe si incluye impuestos o envío. Sin precio de lista ni descuentos |
| Quantity | Transaccional | Unidades en la línea | Decimal (valores enteros) | 1.0 | 1 a 339; 94,4% de las líneas tienen 1 | Unidades, gasto | Valores extremos (339) por revisar. Tipo decimal aunque son enteros |
| Shipping Address State | Geográfica | Estado de envío (código de 2 letras) | Texto | NJ | 52 valores: 50 estados + DC + PR (PR: 36 filas) | Gasto por estado | 87.812 nulos (4,7%): bienes digitales, lockers. Estado de envío ≠ estado de residencia |
| Title | Producto | Título del producto en Amazon | Texto | SanDisk Ultra 16GB Class 10 SDHC… | 824.722 títulos distintos | Análisis de texto, clasificación propia | 89.740 nulos (4,8%). Puede revelar información sensible (salud, medicamentos) |
| ASIN/ISBN (Product Code) | Producto | Código de producto de Amazon | Texto | B0143RTB1E | 939.082 códigos distintos | Llave de producto, conteos por producto | 973 nulos. No hay tabla de productos: el código se repite entre filas |
| Category | Producto | Categoría asignada por Amazon | Texto | FLASH_MEMORY | 1.871 categorías distintas | Gasto por categoría | 89.458 nulos (4,8%), y el nulo baja de 10,4% (2018) a 1,3% (2022): la falta de dato no es constante en el tiempo. 17.156 ASIN aparecen con más de una categoría. Categorías demasiado finas: hay que agruparlas |
| Survey ResponseID | Llave | Identificador aleatorio del participante | Texto | (no se muestra: es de un participante real) | 5.027 valores distintos | Une compras con encuesta | Sin huérfanos: todos los usuarios existen en ambos archivos |

Observaciones transversales:
- **Duplicados exactos:** 6.875 grupos de líneas idénticas (mismo usuario, fecha, precio, cantidad, estado, ASIN, título, categoría), con 11.624 filas "de más". Pueden ser compras repetidas legítimas el mismo día o duplicación de la exportación: sin ID de pedido no se puede saber.
- **Gift cards:** 36.753 líneas por nombre de categoría (la publicación reporta 40.368; la definición exacta puede diferir y se revisa en Fase 2).
- **Pedidos:** hay 824.911 combinaciones usuario-fecha, con promedio de 2,24 líneas y máximo de 117 en un mismo día. Servirían de aproximación a "pedido", pero no son pedidos reales.

## 2. `survey.csv` — 5.027 filas (1 por participante), 23 columnas

Llave primaria: `Survey ResponseID` (única). Los significados salen de `fields.csv` (que contiene la pregunta exacta de cada columna).

| Columna | Clase | Pregunta / significado | Valores observados | Utilidad | Calidad |
|---|---|---|---|---|---|
| Survey ResponseID | Llave | Identificador aleatorio | 5.027 únicos | Unión con compras | — |
| Q-demos-age | Demográfica | Grupo de edad | 18–24, 25–34, 35–44, 45–54, 55–64, 65+ | Segmentación | Muestra joven: 25–44 es ~61% |
| Q-demos-hispanic | Demográfica | Origen hispano/latino | Sí / No | Segmentación | Sin nulos |
| Q-demos-race | Demográfica | Raza (selección múltiple) | Combinaciones separadas por coma | Segmentación | Hay que separar la selección múltiple. Grupos pequeños |
| Q-demos-education | Demográfica | Máximo nivel educativo | 5 niveles | Segmentación | ~61% licenciatura o más |
| Q-demos-income | Demográfica | Ingreso del hogar antes de impuestos | 6 rangos + "Prefer not to say" (76) | Segmentación | Autorreportado, en rangos |
| Q-demos-gender | Demográfica | Género | Female, Male, Other, Prefer not to say | Segmentación | "Other" y "Prefer not to say": celdas pequeñas |
| Q-sexual-orientation | Demográfica (sensible) | Orientación sexual | Heterosexual, LGBTQ+, Prefer not to say | Probablemente no usar | Dato sensible |
| Q-demos-state | Geográfica | Estado de residencia | 52 valores, incluye "I did not reside in the United States" (2) | Residencia vs. envío | Estados con pocos usuarios (ND: 5, WY: 6, MT: 8) |
| Q-amazon-use-howmany | Conductual | Personas que comparten la cuenta | "1 (just me!)" (3.546), 2, 3, 4+ | **Clave:** las compras pueden no ser solo del encuestado | Texto con valor "4+" |
| Q-amazon-use-hh-size | Conductual | Tamaño del hogar | 1 (just me!), 2, 3, 4+ | Control por tamaño de hogar | Texto con "4+" |
| Q-amazon-use-how-oft | Conductual | Frecuencia de pedidos (autorreportada) | <5, 5–10, >10 veces al mes | Contrastar con frecuencia real | Autorreportada |
| Q-substance-use-cigarettes / -marijuana / -alcohol | Salud / hábitos (sensible) | ¿Alguien del hogar o la cuenta consume? | Yes, No, "I stopped in the recent past", Prefer not to say | Probablemente no usar | Sensible. La pregunta es del hogar, no del individuo |
| Q-personal-diabetes | Salud (sensible) | ¿Alguien del hogar tiene diabetes? | Yes, No, Prefer not to say | Probablemente no usar | Sensible |
| Q-personal-wheelchair | Salud (sensible) | ¿Alguien del hogar usa silla de ruedas? | Yes (98), No, Prefer not to say | Probablemente no usar | Sensible, celda pequeña |
| Q-life-changes | Otras | Cambios de vida **en 2021** (selección múltiple) | Mudanza, pérdida de empleo, hijo, embarazo, divorcio… | Análisis de eventos | 3.384 vacíos: no se sabe si es "ninguno" o "no respondió". Solo cubre 2021 |
| Q-sell-YOUR-data | Actitud | ¿Amazon debería poder vender tus datos? | Yes, No, "Yes if I get part of the profit", "I don't know" | Fuera del alcance comercial | Encuesta de opinión |
| Q-sell-consumer-data | Actitud | ¿Las empresas deberían vender datos de consumidores? | Ídem | Fuera del alcance comercial | Ídem |
| Q-small-biz-use | Actitud | ¿Pymes deberían acceder gratis a estos datos? | Yes, No, "I don't know" | Fuera del alcance comercial | Ídem |
| Q-census-use | Actitud | ¿El Census Bureau debería usar datos de compra? | Yes, No, "I don't know" | Fuera del alcance comercial | Ídem |
| Q-research-society | Actitud | ¿Investigadores deberían usar los datos (ej. COVID-19)? | Yes, No, "I don't know" | Fuera del alcance comercial | Ídem |

Sin nulos en la encuesta, salvo `Q-life-changes`.

## 3. `fields.csv`
Diccionario oficial de `survey.csv`: una fila por columna con el texto de la pregunta. Su encabezado tiene una primera columna sin nombre (el índice) y `fields` con el texto.

## 4. Estructura y relaciones

```
survey (5.027 filas)                      purchases (1.850.717 filas)
  PK: Survey ResponseID  1 ────────< N      FK: Survey ResponseID
  23 columnas de usuario                    8 columnas de línea de compra
                                            (sin PK: no hay ID de pedido ni ID de línea)
fields: describe las columnas de survey (no es una tabla de datos)
```
- Relación usuario → compras: uno a muchos, sin huérfanos en ningún sentido.
- **No existe tabla de productos, ni de fechas, ni de geografía.** Producto, categoría y estado están repetidos dentro de `purchases`.
- Relación muchos a muchos latente: un mismo ASIN aparece en muchos usuarios y con títulos o categorías que pueden variar (17.156 ASIN con más de una categoría).
- Un modelo estrella requiere **crear** las dimensiones (calendario, producto, categoría, estado, usuario) y una llave de línea.
