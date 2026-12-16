# Credit Risk Analysis: Early Warning Signs of Loan Default (SQL)

🌐 [English](#english) | [Español](#español)

---

<a name="english"></a>
## 🇬🇧 English

An end-to-end SQL analysis of 682 loans and 1M+ bank transactions to identify which client behaviors, visible **before** a loan is approved, anticipate that it won't be repaid, turned into an automated risk profile and a business simulation.

### 1. Context / Problem
When a bank approves a loan that is not repaid, it loses the money it lent. This individual project answers one question:

> **Which client characteristics and account behaviors, visible before the loan is approved, anticipate that a loan will not be repaid?**

I used the [Berka dataset (PKDD'99 Financial Dataset)](https://www.kaggle.com/datasets/marceloventura/the-berka-dataset/data): real, anonymized data from a Czech bank (1993–1998) with 8 related tables.

| Table | Rows | Content |
|---|---|---|
| `trans` | 1,056,320 | Account transactions |
| `order` | 6,471 | Standing payment orders |
| `client` | 5,369 | Clients (birth date and gender encoded in one number) |
| `disp` | 5,369 | Links clients to accounts (owner / authorized user) |
| `account` | 4,500 | Accounts |
| `card` | 892 | Credit cards |
| `loan` | 682 | Loans and their status |
| `district` | 77 | Socioeconomic data by district |

```
district ──< client ──< disp >── account ──< loan
    │                    │          ├──< trans
    └──< account         └──< card  └──< order
```

Loans are classified as A (finished, paid), B (finished, not paid), C (running, up to date) and D (running, in debt). I grouped them as **good (A + C)** and **bad (B + D)**: 76 of 682 loans are bad, a **base default rate of 11.1%**, the benchmark for every segment in the analysis.

The analysis followed the **5 Cs of credit**, the framework banks use to evaluate borrowers, moving from the data closest to the loan to the most indirect: (1) explore and clean the data, (2) analyze loan characteristics, (3) analyze account behavior before the loan (*Capacity, Character, Capital*), (4) analyze the client profile and economic context (*Conditions*), and (5) combine the strongest signals into a risk profile and simulate its business impact. *Collateral*, the fifth C, is not available in the data.

**Scope.** In scope: default rates by loan characteristics, account behavior, client profile and district context, and a final risk view. Out of scope: machine learning models, a full dashboard and profitability analysis (the dataset has no interest rates).

![Tasa de impago según el número de alertas de advertencia temprana](images/credit_risk_cover.png)

### 2. My Contribution
I was responsible for the full project: choosing the business problem and dataset, setting up the BigQuery environment, loading and troubleshooting the raw data, running and validating every query, interpreting the results, and documenting the process, findings and limitations. I worked with Claude (Anthropic) as a SQL mentor and analysis partner; see [section 6](#ai-en) for exactly how.

### 3. Process and Decisions
- **Data quality and relationships first:** Before any analysis, I checked table sizes, primary key uniqueness, the relationships between tables, date ranges and empty values. This confirmed that each account has at most one loan and exactly one owner, so joins would not duplicate rows.
- **Clean views instead of modifying raw data:** I built clean views (`v_*`) rather than altering the original tables, keeping the raw data intact and the whole cleaning process reproducible in code. It also works within the BigQuery Sandbox, which does not allow `INSERT` or `UPDATE`.
- **Decoding and fixing the data instead of discarding it:** Dates were stored as numbers (`930705`), gender was hidden inside the birth number (50 added to the month for women), and categories were in Czech. I converted, decoded and translated them in SQL. `PARSE_DATE` turned 1911 into 2011 (two-digit years from 00 to 68 are read as 2000–2068), so I built birth dates manually, and the oldest client, born in 1911, confirmed the fix.
- **Investigating "missing" data before labeling it:** 17% of transactions had no operation type. Instead of dropping them, I found they matched the 183,114 interest credits exactly: automatic bank postings, not missing data. I labeled them and kept them.
- **Avoiding data leakage:** I only used information available **before** each loan was approved: transactions in the 90 days prior, and credit cards issued before the loan date. Later transactions reflect the default itself and would mix cause and effect. I first confirmed every account had at least 102 days of history, so the window was fair for all loans.
- **Default rate as an average:** Encoding bad loans as 1 and good loans as 0 (`is_bad`) turns the default rate of any segment into `AVG(is_bad)`, and every result is compared against the 11.1% base rate.
- **Comparable segments:** I used quartiles (`NTILE(4)`) instead of hand-picked ranges, so every group has the same number of loans and rates are comparable.
- **Following each finding with "relative to what?":** After finding that higher monthly payments default more, I measured the payment relative to each client's income (`payment_to_inflow`), which turned out to be a stronger signal.
- **Medians when averages lie:** The average payment-to-income ratio for bad loans came out at 7.0, which is implausible. I traced it to 3 accounts with almost no income, kept them because they are real, and compared groups with the median (0.18 vs. 0.14).
- **Documenting data issues instead of hiding them:** I found 30 loan owners aged 13 to 17. Since the cause can't be verified, age does not affect default and removing them would not change the conclusions, I kept them and documented the issue as a limitation.
- **Automated, reusable output:** The final view, `vw_loan_risk_profile`, calculates its thresholds with `APPROX_QUANTILES` instead of hard-coded numbers, so the risk profile updates itself if new loans are loaded.
- **Validation after every step:** Each transformation and join is followed by a validation query (row counts, duplicates, nulls, ranges), documented in the SQL files.

**Main challenges**

| Challenge | Solution |
|---|---|
| Files loaded with the wrong delimiter, merging all columns into one | Reloaded the tables with `;` as the delimiter, using the "overwrite table" option |
| Dates stored as numbers (YYMMDD) | Converted with `PARSE_DATE('%y%m%d', ...)` |
| Gender encoded in the birth number | Decoded with integer arithmetic (`DIV`, `MOD`) |
| Two-digit years read as 20xx | Built birth dates manually, adding 1900 |
| Categories in Czech | Translated with `CASE` |
| `order` is a reserved SQL word | Referenced the table with backticks |
| An implausible average driven by outliers | Investigated the extreme cases and used the median |
| Underage loan owners | Kept and documented as a dataset limitation |

### 4. Outcome / Learning

**Main finding:** account behavior before the loan predicts default; demographics don't.

- **Loan characteristics:** Default rises steadily with the monthly payment, from 5.3% in the lowest quartile to **19.4%** in the highest. Loan amount works as a threshold: loans above ~212,000 have a **20.0%** default rate and account for 45% of all defaults. Loan term does not explain default (11.5%–12.3% for every term above 12 months).

| Monthly payment (quartile) | Default rate |
|---|---|
| Q1 (304–2,477) | 5.3% |
| Q2 (2,477–3,937) | 8.8% |
| Q3 (3,943–5,814) | 11.2% |
| Q4 (5,814–9,910) | **19.4%** |

- **Account behavior before the loan (strongest signals):**

| Signal | Default rate | vs. base (11.1%) |
|---|---|---|
| Account went negative in the 90 days before the loan | **100%** (15 of 15) | +88.9 pts |
| Monthly payment higher than monthly income | **64%** (9 of 14) | ~6× |
| Lowest average balance (Q1, below ~29,500) | **25.1%** | 57% of all defaults |
| Highest payment-to-income ratio (Q4, above ~21%) | **21.8%** | 4.6× the lowest quartile |

Before their loans, clients who defaulted had a 32% lower average balance, less than half the minimum balance and 16% lower income than clients who repaid.

- **Client profile and economic context:** Age, gender and district salary showed no relationship with default (all within about 1 point of the average). District unemployment had a real but moderate effect, from 7.6% in the lowest-unemployment districts to 14.1% in the highest. None of the 36 clients with a card issued before the loan defaulted (about 4 would be expected), though the sample is small and a card likely reflects a stronger relationship with the bank rather than causing repayment.

- **Risk profile:** The final view assigns each loan 4 alerts: negative balance, low balance, high payment burden and high district unemployment. The signals add up, and risk nearly triples from 1 to 2 alerts.

| Alerts | Loans | Default rate |
|---|---|---|
| 0 | 333 | 5.7% |
| 1 | 221 | 8.1% |
| 2 | 94 | 23.4% |
| 3 | 31 | 45.2% |
| 4 | 3 | 100% |

| Risk level | Loans | Default rate | Share of all defaults |
|---|---|---|---|
| High (negative balance or 2+ alerts) | 128 (19%) | 30.5% | **51%** |
| Medium (1 alert) | 221 (32%) | 8.1% | 24% |
| Low (no alerts) | 333 (49%) | 5.7% | 25% |

- **Business simulation:** Rejecting High-risk loans would have avoided **39 of 76 defaults (51%)** and lowered the default rate of approved loans from **11.1% to 6.7%** (−40%). The trade-off: 89 good clients rejected, about 2.3 per default avoided. Whether that pays off depends on the loss per default versus the profit per good loan, which the dataset can't quantify.

**Recommendations**
1. Make a negative balance in the 90 days before the application an automatic red flag: it identified 20% of all defaults with no false positives in this data.
2. Evaluate the payment relative to income, not the loan amount alone, with a review threshold when the payment exceeds ~20% of the client's monthly income.
3. Send High-risk applications to manual review or offer a smaller loan instead of rejecting them outright. A smaller loan lowers the payment burden, the main driver of default, without losing the client.
4. Do not use age or gender in credit decisions: they do not predict default in this data, and using them could introduce bias.
5. Use `vw_loan_risk_profile` as the base for a monitoring report; its thresholds update automatically as new data is loaded.

**Limitations**
- Small sample (76 bad loans): I only drew conclusions from large differences or consistent trends, not from 2–3 point gaps.
- The signals anticipate default but do not prove they cause it.
- No interest rates or profitability data, so the cost of rejecting good clients could not be quantified.
- Average balance is calculated per transaction, not per day: an approximation suitable for exploratory analysis.
- Data from 1993–1998 in a single country; patterns may differ in other markets.
- 30 loan owners under 18, an inconsistency in the source data.

**Next steps:** quantify the trade-off with interest rate and loss data, build a dashboard on top of `vw_loan_risk_profile`, and test the rules on a separate time period.

**What I learned**
- Writing intermediate and advanced SQL: window functions (`NTILE`, `SUM() OVER()`), joins with date ranges, conditional aggregation (`COUNTIF`, `SUM(IF())`), scalar subqueries and views.
- Checking table granularity before joining, and validating row counts after every join.
- Recognizing data leakage and designing the analysis around the information available at decision time.
- Questioning results that don't make sense instead of reporting them, and knowing when the median is a better summary than the average.
- Framing a technical analysis with an industry framework (the 5 Cs of credit) and turning findings into a business recommendation that shows its costs, not only its benefits.

### 5. Tools Used
- SQL (Google BigQuery Sandbox)
- GitHub

<a name="ai-en"></a>
### 6. Use of AI
I used **Claude (Anthropic)** as a SQL mentor and analysis partner throughout the project. I'm transparent about it because knowing how to work with AI responsibly is part of being an analyst today.

**How I used AI**
- **Planning:** choosing a project that filled a gap in my portfolio (finance), finding a suitable dataset, defining the scope and breaking the work into sessions.
- **Writing SQL:** drafting the queries for each stage, especially techniques I was still learning, such as window functions, date-range joins and `APPROX_QUANTILES`.
- **Learning:** asking for line-by-line explanations of every query until I understood what it does and why, so I can explain and modify it myself.
- **Documentation:** structuring the comments in the SQL files and drafting this README.

**What I did**
- Set up the BigQuery environment, loaded the data and solved the loading issues.
- Ran every query, checked every result and brought the outputs back for analysis.
- Validated the data at every step and raised issues such as the underage loan owners.
- Reviewed the options at each decision point, decided which to apply and how to frame the recommendations.
- Reviewed and edited all the documentation.

**How I made sure the work is reliable**
- Every number in this README comes from a query I ran on the real data, not from the AI.
- Every transformation is followed by a validation query.
- When a result didn't add up (the 7.0 payment-to-income average), I investigated it instead of reporting it.

### 7. Evidence
- 🗂️ SQL scripts, documented with results and decisions below every query:

```
credit-risk-sql/
├── README.md
└── sql/
    ├── 01_exploracion.sql              # Table sizes, keys, relationships, data quality
    ├── 02_limpieza.sql                 # Clean views (v_*): dates, gender, translations
    ├── 03_tasa_impago.sql              # Default rate by amount, term and payment
    ├── 04_comportamiento_previo.sql    # Account behavior before the loan
    ├── 05_segmentos.sql                # Client profile and district context
    └── 06_vw_loan_risk_profile.sql     # Final risk view and business simulation
```

- 🧮 Final output: the `vw_loan_risk_profile` view in `06_vw_loan_risk_profile.sql`

---

<a name="español"></a>
# Análisis de riesgo de crédito: señales tempranas de impago (SQL)

## 🇪🇸 Español

Un análisis integral en SQL de 682 préstamos y más de 1 millón de transacciones bancarias para identificar qué comportamientos del cliente, visibles **antes** de aprobar un préstamo, anticipan que no se pagará. Los resultados se convirtieron en un perfil de riesgo automatizado y una simulación de impacto en el negocio.

### 1. Contexto / Problema
Cuando un banco aprueba un préstamo que no se paga, pierde el dinero que prestó. Este proyecto individual responde una pregunta:

> **¿Qué características y comportamientos de los clientes, visibles antes de aprobar el préstamo, anticipan que no se pagará?**

Usé el [dataset Berka (PKDD'99 Financial Dataset)](https://www.kaggle.com/datasets/marceloventura/the-berka-dataset/data): datos reales y anonimizados de un banco checo (1993–1998), con 8 tablas relacionadas.

| Tabla | Filas | Contenido |
|---|---|---|
| `trans` | 1,056,320 | Transacciones de las cuentas |
| `order` | 6,471 | Órdenes de pago domiciliadas |
| `client` | 5,369 | Clientes (fecha de nacimiento y género codificados en un número) |
| `disp` | 5,369 | Une clientes con cuentas (titular / usuario autorizado) |
| `account` | 4,500 | Cuentas |
| `card` | 892 | Tarjetas de crédito |
| `loan` | 682 | Préstamos y su estado |
| `district` | 77 | Datos socioeconómicos por distrito |

```
district ──< client ──< disp >── account ──< loan
    │                    │          ├──< trans
    └──< account         └──< card  └──< order
```

Los préstamos están clasificados como A (terminado y pagado), B (terminado sin pagar), C (vigente al corriente) y D (vigente con deuda). Los agrupé como **buenos (A + C)** y **malos (B + D)**: 76 de 682 préstamos son malos, una **tasa base de impago de 11.1%**, que es la referencia para cada segmento del análisis.

El análisis siguió las **5 C del crédito**, el marco que usan los bancos para evaluar a quién prestar, avanzando del dato más cercano al préstamo al más indirecto: (1) explorar y limpiar los datos, (2) analizar las características del préstamo, (3) analizar el comportamiento de la cuenta antes del préstamo (*capacidad, historial y capital*), (4) analizar el perfil del cliente y su entorno económico (*condiciones*), y (5) combinar las señales más fuertes en un perfil de riesgo y simular su impacto en el negocio. La *garantía*, la quinta C, no está disponible en los datos.

![Tasa de impago según el número de alertas de advertencia temprana](images/credit_risk_cover.png)

**Alcance.** Dentro: tasas de impago por características del préstamo, comportamiento de la cuenta, perfil del cliente y entorno del distrito, y una vista final de riesgo. Fuera: modelos de machine learning, un dashboard completo y análisis de rentabilidad (el dataset no incluye tasas de interés).

### 2. Mi Contribución
Fui responsable de todo el proyecto: elegir el problema de negocio y el dataset, configurar el entorno de BigQuery, cargar los datos y resolver los problemas de carga, correr y validar cada consulta, interpretar los resultados, y documentar el proceso, los hallazgos y las limitaciones. Trabajé con Claude (Anthropic) como mentor de SQL y compañero de análisis; en la [sección 6](#ai-es) explico exactamente cómo.

### 3. Proceso y Decisiones
- **Primero la calidad de los datos y sus relaciones:** Antes de analizar, revisé el tamaño de las tablas, la unicidad de las llaves, las relaciones entre tablas, los rangos de fechas y los valores vacíos. Así confirmé que cada cuenta tiene como máximo un préstamo y exactamente un titular, por lo que los joins no duplicarían filas.
- **Vistas limpias en lugar de modificar los datos originales:** Construí vistas limpias (`v_*`) en lugar de alterar las tablas originales, para mantener los datos intactos y todo el proceso de limpieza reproducible en código. Además, funciona dentro del sandbox de BigQuery, que no permite `INSERT` ni `UPDATE`.
- **Decodificar y corregir los datos en lugar de descartarlos:** Las fechas estaban guardadas como números (`930705`), el género estaba escondido en el número de nacimiento (a las mujeres se les suma 50 al mes) y las categorías estaban en checo. Las convertí, decodifiqué y traduje en SQL. `PARSE_DATE` convertía 1911 en 2011 (los años de dos dígitos del 00 al 68 se leen como 2000–2068), así que armé las fechas de nacimiento a mano; el cliente más antiguo, nacido en 1911, confirmó la corrección.
- **Investigar los datos "faltantes" antes de etiquetarlos:** El 17% de las transacciones no tenía tipo de operación. En lugar de eliminarlas, encontré que coincidían exactamente con los 183,114 abonos de intereses: movimientos automáticos del banco, no datos perdidos. Los etiqueté y los conservé.
- **Evitar la fuga de información (*data leakage*):** Solo usé información disponible **antes** de aprobar cada préstamo: las transacciones de los 90 días previos y las tarjetas emitidas antes de la fecha del préstamo. Las transacciones posteriores reflejan el impago en sí y mezclarían causa y efecto. Primero confirmé que todas las cuentas tenían al menos 102 días de historial, para que la ventana fuera justa para todos los préstamos.
- **La tasa de impago como promedio:** Al codificar los préstamos malos como 1 y los buenos como 0 (`is_bad`), la tasa de impago de cualquier segmento es simplemente `AVG(is_bad)`, y cada resultado se compara contra la tasa base de 11.1%.
- **Segmentos comparables:** Usé cuartiles (`NTILE(4)`) en lugar de rangos elegidos a mano, para que todos los grupos tengan el mismo número de préstamos y sus tasas sean comparables.
- **Preguntar "¿relativo a qué?" después de cada hallazgo:** Al encontrar que las mensualidades más altas se pagan peor, medí la mensualidad en relación con el ingreso de cada cliente (`payment_to_inflow`), que resultó ser una señal más fuerte.
- **La mediana cuando el promedio engaña:** El promedio de la carga mensualidad/ingreso de los préstamos malos salió en 7.0, un valor imposible. Lo rastreé hasta 3 cuentas casi sin ingresos, las conservé porque son reales y comparé los grupos con la mediana (0.18 contra 0.14).
- **Documentar los problemas de datos en lugar de esconderlos:** Encontré 30 titulares de entre 13 y 17 años. Como no se puede verificar la causa, la edad no influye en el impago y eliminarlos no cambiaría las conclusiones, los conservé y lo documenté como limitación.
- **Un resultado automatizado y reutilizable:** La vista final, `vw_loan_risk_profile`, calcula sus umbrales con `APPROX_QUANTILES` en lugar de números escritos a mano, así que el perfil de riesgo se actualiza solo si se cargan préstamos nuevos.
- **Validación después de cada paso:** Cada transformación y cada join van seguidos de una consulta de validación (conteos de filas, duplicados, nulos, rangos), documentada en los archivos SQL.

**Principales desafíos**

| Desafío | Solución |
|---|---|
| Archivos cargados con el delimitador incorrecto, con todas las columnas en una | Recargué las tablas con `;` como delimitador, usando la opción "reemplazar tabla" |
| Fechas guardadas como números (YYMMDD) | Las convertí con `PARSE_DATE('%y%m%d', ...)` |
| Género codificado en el número de nacimiento | Lo decodifiqué con aritmética entera (`DIV`, `MOD`) |
| Años de dos dígitos interpretados como 20xx | Armé las fechas de nacimiento a mano, sumando 1900 |
| Categorías en checo | Las traduje con `CASE` |
| `order` es una palabra reservada de SQL | Referencié la tabla con comillas invertidas |
| Un promedio imposible causado por valores extremos | Investigué los casos extremos y usé la mediana |
| Titulares menores de edad | Los conservé y los documenté como limitación del dataset |

### 4. Resultado / Aprendizaje

**Hallazgo principal:** el comportamiento de la cuenta antes del préstamo predice el impago; las características demográficas no.

- **Características del préstamo:** El impago sube de forma constante con la mensualidad, de 5.3% en el cuartil más bajo a **19.4%** en el más alto. El monto funciona como un umbral: los préstamos de más de ~212,000 tienen una tasa de impago de **20.0%** y concentran el 45% de todos los impagos. El plazo no explica el impago (11.5%–12.3% en todos los plazos mayores a 12 meses).

| Mensualidad (cuartil) | Tasa de impago |
|---|---|
| Q1 (304–2,477) | 5.3% |
| Q2 (2,477–3,937) | 8.8% |
| Q3 (3,943–5,814) | 11.2% |
| Q4 (5,814–9,910) | **19.4%** |

- **Comportamiento de la cuenta antes del préstamo (las señales más fuertes):**

| Señal | Tasa de impago | vs. tasa base (11.1%) |
|---|---|---|
| La cuenta estuvo en negativo en los 90 días previos | **100%** (15 de 15) | +88.9 pts |
| Mensualidad mayor que el ingreso mensual | **64%** (9 de 14) | ~6 veces |
| Saldo promedio más bajo (Q1, menos de ~29,500) | **25.1%** | 57% de todos los impagos |
| Carga mensualidad/ingreso más alta (Q4, más de ~21%) | **21.8%** | 4.6 veces el cuartil más bajo |

Antes de su préstamo, los clientes que no pagaron tenían 32% menos saldo promedio, menos de la mitad de saldo mínimo y 16% menos ingresos que los que sí pagaron.

- **Perfil del cliente y entorno económico:** La edad, el género y el salario del distrito no mostraron relación con el impago (todos a menos de 1 punto del promedio). El desempleo del distrito tuvo un efecto real pero moderado, de 7.6% en los distritos con menos desempleo a 14.1% en los de más. Ninguno de los 36 clientes con tarjeta emitida antes del préstamo dejó de pagar (se esperarían unos 4), aunque la muestra es pequeña y la tarjeta probablemente refleja una relación más sólida con el banco, más que ser la causa del pago.

- **Perfil de riesgo:** La vista final asigna a cada préstamo 4 alertas: saldo negativo, saldo bajo, carga de mensualidad alta y desempleo alto en el distrito. Las señales se suman, y el riesgo casi se triplica al pasar de 1 a 2 alertas.

| Alertas | Préstamos | Tasa de impago |
|---|---|---|
| 0 | 333 | 5.7% |
| 1 | 221 | 8.1% |
| 2 | 94 | 23.4% |
| 3 | 31 | 45.2% |
| 4 | 3 | 100% |

| Nivel de riesgo | Préstamos | Tasa de impago | % de todos los impagos |
|---|---|---|---|
| Alto (saldo negativo o 2+ alertas) | 128 (19%) | 30.5% | **51%** |
| Medio (1 alerta) | 221 (32%) | 8.1% | 24% |
| Bajo (sin alertas) | 333 (49%) | 5.7% | 25% |

- **Simulación de negocio:** Rechazar los préstamos de riesgo Alto habría evitado **39 de 76 impagos (51%)** y bajado la tasa de impago de los préstamos aprobados de **11.1% a 6.7%** (−40%). El costo: 89 buenos clientes rechazados, unos 2.3 por cada impago evitado. Si conviene o no depende de la pérdida por impago frente a la ganancia por préstamo bueno, algo que el dataset no permite cuantificar.

**Recomendaciones**
1. Convertir un saldo negativo en los 90 días previos a la solicitud en una alerta automática: identificó el 20% de todos los impagos sin falsos positivos en estos datos.
2. Evaluar la mensualidad en relación con el ingreso, no solo el monto del préstamo, con un umbral de revisión cuando la mensualidad supere ~20% del ingreso mensual del cliente.
3. Enviar las solicitudes de riesgo Alto a revisión manual u ofrecer un monto menor en lugar de rechazarlas directamente. Un monto menor reduce la carga de la mensualidad, el principal factor de impago, sin perder al cliente.
4. No usar la edad ni el género en las decisiones de crédito: no predicen el impago en estos datos, y usarlos podría introducir sesgos.
5. Usar `vw_loan_risk_profile` como base de un reporte de monitoreo; sus umbrales se actualizan solos al cargar datos nuevos.

**Limitaciones**
- Muestra pequeña (76 préstamos malos): solo saqué conclusiones de diferencias grandes o tendencias consistentes, no de diferencias de 2 o 3 puntos.
- Las señales anticipan el impago, pero no prueban que lo causen.
- No hay tasas de interés ni datos de rentabilidad, así que no se pudo cuantificar el costo de rechazar buenos clientes.
- El saldo promedio se calcula por transacción, no por día: una aproximación adecuada para un análisis exploratorio.
- Datos de 1993–1998 de un solo país; los patrones pueden ser distintos en otros mercados.
- 30 titulares menores de 18 años, una inconsistencia de los datos de origen.

**Siguientes pasos:** cuantificar el balance costo-beneficio con datos de tasas de interés y pérdidas, construir un dashboard sobre `vw_loan_risk_profile`, y probar las reglas en un periodo de tiempo distinto.

**Qué aprendí**
- A escribir SQL intermedio y avanzado: funciones de ventana (`NTILE`, `SUM() OVER()`), joins con rangos de fechas, agregación condicional (`COUNTIF`, `SUM(IF())`), subconsultas escalares y vistas.
- A revisar la granularidad de las tablas antes de unirlas y a validar los conteos de filas después de cada join.
- A reconocer la fuga de información y diseñar el análisis con la información disponible al momento de decidir.
- A cuestionar los resultados que no tienen sentido en lugar de reportarlos, y a saber cuándo la mediana resume mejor que el promedio.
- A enmarcar un análisis técnico con un marco de la industria (las 5 C del crédito) y a convertir los hallazgos en una recomendación de negocio que muestra sus costos, no solo sus beneficios.

### 5. Herramientas Utilizadas
- SQL (Google BigQuery Sandbox)
- GitHub

<a name="ai-es"></a>
### 6. Uso de IA
Usé **Claude (Anthropic)** como mentor de SQL y compañero de análisis durante todo el proyecto. Lo explico con transparencia porque saber trabajar con IA de forma responsable es parte del trabajo de una analista hoy.

**Cómo usé la IA**
- **Planeación:** elegir un proyecto que cubriera un hueco de mi portafolio (finanzas), encontrar un dataset adecuado, definir el alcance y dividir el trabajo en sesiones.
- **Escritura de SQL:** redactar las consultas de cada etapa, sobre todo las técnicas que todavía estaba aprendiendo, como funciones de ventana, joins con rangos de fechas y `APPROX_QUANTILES`.
- **Aprendizaje:** pedir explicaciones línea por línea de cada consulta hasta entender qué hace y por qué, para poder explicarla y modificarla yo misma.
- **Documentación:** estructurar los comentarios de los archivos SQL y redactar este README.

**Qué hice yo**
- Configuré el entorno de BigQuery, cargué los datos y resolví los problemas de carga.
- Corrí cada consulta, revisé cada resultado y los llevé de vuelta para analizarlos.
- Validé los datos en cada paso y señalé problemas como los titulares menores de edad.
- Revisé las opciones en cada punto de decisión, decidí cuáles aplicar y cómo plantear las recomendaciones.
- Revisé y edité toda la documentación.

**Cómo me aseguré de que el trabajo es confiable**
- Cada número de este README viene de una consulta que corrí sobre los datos reales, no de la IA.
- Cada transformación va seguida de una consulta de validación.
- Cuando un resultado no cuadraba (el promedio de 7.0 en la carga mensualidad/ingreso), lo investigué en lugar de reportarlo.

### 7. Evidencias
- 🗂️ Scripts SQL, documentados con los resultados y decisiones debajo de cada consulta:

```
credit-risk-sql/
├── README.md
└── sql/
    ├── 01_exploracion.sql              # Tamaño de tablas, llaves, relaciones, calidad de datos
    ├── 02_limpieza.sql                 # Vistas limpias (v_*): fechas, género, traducciones
    ├── 03_tasa_impago.sql              # Tasa de impago por monto, plazo y mensualidad
    ├── 04_comportamiento_previo.sql    # Comportamiento de la cuenta antes del préstamo
    ├── 05_segmentos.sql                # Perfil del cliente y entorno del distrito
    └── 06_vw_loan_risk_profile.sql     # Vista final de riesgo y simulación de negocio
```

- 🧮 Resultado final: la vista `vw_loan_risk_profile` en `06_vw_loan_risk_profile.sql`
