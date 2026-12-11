-- ============================================================
-- 02 · Limpieza: vistas limpias (v_*)
-- Proyecto: Credit Risk Analysis – Retail Bank (SQL)
-- Herramienta: Google BigQuery (Sandbox)
--
-- Decisión de diseño: en lugar de modificar las tablas originales se crean
-- vistas limpias. Así los datos originales quedan intactos, la limpieza queda
-- documentada en código reproducible y no se depende de INSERT/UPDATE,
-- que el sandbox de BigQuery no permite.
-- ============================================================


-- 1. Préstamos
-- - Fecha convertida de número YYMMDD a DATE.
-- - is_bad = 1 para préstamos malos (B y D). Con 1/0, AVG(is_bad) da
--   directamente la tasa de impago de cualquier segmento.
-- Validación: 682 préstamos del 1993-07-05 al 1998-12-08; 76 malos.
CREATE OR REPLACE VIEW berka.v_loan AS
SELECT
  loan_id,
  account_id,
  PARSE_DATE('%y%m%d', CAST(date AS STRING)) AS loan_date,
  amount,
  duration,
  payments,
  status,
  IF(status IN ('B', 'D'), 1, 0) AS is_bad
FROM berka.loan;


-- 2. Clientes
-- birth_number tiene formato YYMMDD y a las mujeres se les suma 50 al mes
-- (706213 = mujer nacida el 13/12/1970). Se separan género y fecha.
-- Desafío: PARSE_DATE con año de 2 dígitos interpreta 00–68 como 2000–2068,
-- así que un cliente nacido en 1911 quedaría en 2011. Por eso la fecha se
-- arma a mano sumando 1900.
-- Validación: 2,724 hombres y 2,645 mujeres; nacimientos de 1911 a 1987;
--             0 fechas nulas.
CREATE OR REPLACE VIEW berka.v_client AS
WITH base AS (
  SELECT
    client_id,
    district_id,
    SAFE_CAST(birth_number AS INT64) AS bn
  FROM berka.client
)
SELECT
  client_id,
  district_id,
  IF(MOD(DIV(bn, 100), 100) > 50, 'F', 'M') AS gender,
  DATE(
    1900 + DIV(bn, 10000),
    MOD(DIV(bn, 100), 100) - IF(MOD(DIV(bn, 100), 100) > 50, 50, 0),
    MOD(bn, 100)
  ) AS birth_date
FROM base;


-- 3. Cuentas
-- Traducción del checo de la frecuencia del estado de cuenta.
-- Validación: monthly 4,167 · weekly 240 · after_transaction 93 · 0 nulos.
CREATE OR REPLACE VIEW berka.v_account AS
SELECT
  account_id,
  district_id,
  CASE frequency
    WHEN 'POPLATEK MESICNE'   THEN 'monthly'
    WHEN 'POPLATEK TYDNE'     THEN 'weekly'
    WHEN 'POPLATEK PO OBRATU' THEN 'after_transaction'
  END AS statement_frequency,
  PARSE_DATE('%y%m%d', CAST(date AS STRING)) AS open_date
FROM berka.account;


-- 4. Transacciones
-- - Traducción de type, operation y k_symbol; los vacíos se etiquetan como
--   'sin_categoria' en lugar de eliminarse (son movimientos reales).
-- - signed_amount: ingresos positivos y salidas negativas, para calcular
--   flujos netos con SUM().
-- Validación: ningún valor nulo ni en checo.
--   operation: cash_withdrawal 434,918 · transfer_out 208,283
--              sin_categoria 183,114 · cash_deposit 156,743
--              transfer_in 65,226 · card_withdrawal 8,036
--   k_symbol:  sin_categoria 535,314 · interest 183,114 · statement_fee 155,832
--              household 118,065 · pension 30,338 · insurance 18,500
--              loan_payment 13,580 · penalty_interest 1,577
-- Hallazgo: las 183,114 transacciones sin operation coinciden con las 183,114
-- de intereses: son abonos automáticos del banco, no datos faltantes.
CREATE OR REPLACE VIEW berka.v_trans AS
SELECT
  trans_id,
  account_id,
  PARSE_DATE('%y%m%d', CAST(date AS STRING)) AS trans_date,
  CASE type
    WHEN 'PRIJEM' THEN 'credit'
    ELSE 'debit'                       -- VYDAJ y VYBER son salidas
  END AS trans_type,
  CASE operation
    WHEN 'VKLAD'          THEN 'cash_deposit'
    WHEN 'PREVOD Z UCTU'  THEN 'transfer_in'
    WHEN 'VYBER'          THEN 'cash_withdrawal'
    WHEN 'VYBER KARTOU'   THEN 'card_withdrawal'
    WHEN 'PREVOD NA UCET' THEN 'transfer_out'
    ELSE 'sin_categoria'
  END AS operation,
  CASE TRIM(k_symbol)
    WHEN 'POJISTNE'    THEN 'insurance'
    WHEN 'SLUZBY'      THEN 'statement_fee'
    WHEN 'UROK'        THEN 'interest'
    WHEN 'SANKC. UROK' THEN 'penalty_interest'   -- interés por saldo negativo
    WHEN 'SIPO'        THEN 'household'
    WHEN 'DUCHOD'      THEN 'pension'
    WHEN 'UVER'        THEN 'loan_payment'
    ELSE 'sin_categoria'
  END AS k_symbol,
  amount,
  IF(type = 'PRIJEM', amount, -amount) AS signed_amount,
  balance
FROM berka.trans;


-- 5. Tarjetas
-- La fecha de emisión viene como '931107 00:00:00'; se toman los 6 primeros
-- caracteres y se convierten a DATE.
-- Validación: classic 659 · junior 145 · gold 88.
CREATE OR REPLACE VIEW berka.v_card AS
SELECT
  card_id,
  disp_id,
  type AS card_type,
  PARSE_DATE('%y%m%d', SUBSTR(CAST(issued AS STRING), 1, 6)) AS issued_date
FROM berka.card;


-- 6. Distritos
-- Las columnas vienen como A1…A16; se renombran y se conservan solo las
-- variables socioeconómicas útiles para el análisis de riesgo.
-- SAFE_CAST porque algunos valores faltantes vienen como '?'.
-- Se calcula la tasa de crímenes por cada 1,000 habitantes para poder
-- comparar distritos de distinto tamaño.
CREATE OR REPLACE VIEW berka.v_district AS
SELECT
  A1 AS district_id,
  A2 AS district_name,
  A3 AS region,
  SAFE_CAST(A4  AS INT64)   AS inhabitants,
  SAFE_CAST(A10 AS FLOAT64) AS urban_ratio_pct,
  SAFE_CAST(A11 AS INT64)   AS avg_salary,
  SAFE_CAST(A12 AS FLOAT64) AS unemployment_95,
  SAFE_CAST(A13 AS FLOAT64) AS unemployment_96,
  SAFE_CAST(A14 AS INT64)   AS entrepreneurs_per_1000,
  ROUND(1000 * SAFE_CAST(A16 AS INT64) / SAFE_CAST(A4 AS INT64), 1)
    AS crimes_per_1000_96
FROM berka.district;


-- ============================================================
-- Validaciones
-- ============================================================

-- Traducciones: ningún valor debe salir NULL ni en checo.
SELECT 'account.frequency' AS campo, statement_frequency AS valor, COUNT(*) AS n
FROM berka.v_account GROUP BY valor
UNION ALL
SELECT 'trans.operation', operation, COUNT(*)
FROM berka.v_trans GROUP BY operation
UNION ALL
SELECT 'trans.k_symbol', k_symbol, COUNT(*)
FROM berka.v_trans GROUP BY k_symbol
UNION ALL
SELECT 'card.type', card_type, COUNT(*)
FROM berka.v_card GROUP BY card_type
ORDER BY campo, n DESC;

-- Distritos: 77 filas y cuántos valores quedaron nulos por el '?'.
SELECT
  COUNT(*)                          AS distritos,
  COUNTIF(unemployment_95 IS NULL)  AS unemployment_95_nulos,
  COUNTIF(unemployment_96 IS NULL)  AS unemployment_96_nulos,
  MIN(avg_salary)                   AS salario_min,
  MAX(avg_salary)                   AS salario_max,
  MIN(unemployment_96)              AS desempleo_min,
  MAX(unemployment_96)              AS desempleo_max
FROM berka.v_district;
