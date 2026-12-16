-- ============================================================
-- 06 · Perfil de riesgo final: vw_loan_risk_profile
-- Proyecto: Credit Risk Analysis – Retail Bank (SQL)
-- Herramienta: Google BigQuery (Sandbox)
--
-- Pregunta: ¿las señales de riesgo se suman? ¿Cuánto impago habría evitado
--           el banco si las hubiera usado al aprobar préstamos?
--
-- La vista asigna a cada préstamo 4 alertas basadas en los hallazgos más
-- fuertes de los análisis anteriores:
--   flag_saldo_negativo → la cuenta estuvo en negativo en los 90 días previos
--                         (15 de 15 no pagaron · 04_comportamiento_previo.sql)
--   flag_saldo_bajo     → saldo promedio en el 25% más bajo (25.1% de impago)
--   flag_carga_alta     → mensualidad/ingreso en el 25% más alto (21.8%)
--   flag_desempleo_alto → distrito en el 25% con más desempleo (14.1%)
--
-- nivel_riesgo:
--   Alto  → saldo negativo, o 2+ de las otras alertas
--   Medio → 1 alerta
--   Bajo  → ninguna alerta
--
-- Automatización: los umbrales no están escritos a mano; se calculan con
-- APPROX_QUANTILES sobre los datos. Si se cargan préstamos nuevos, los
-- umbrales y las alertas se recalculan solos.
-- Referencia: tasa base de impago = 11.1% (76 de 682).
-- ============================================================


-- 1. Vista final
CREATE OR REPLACE VIEW berka.vw_loan_risk_profile AS
WITH umbrales AS (
  -- Una sola fila con los percentiles que definen cada alerta
  SELECT
    APPROX_QUANTILES(avg_balance_90d,   4)[OFFSET(1)] AS saldo_p25,
    APPROX_QUANTILES(payment_to_inflow, 4)[OFFSET(3)] AS carga_p75,
    APPROX_QUANTILES(unemployment_96,   4)[OFFSET(3)] AS desempleo_p75
  FROM berka.v_loan_profile
),
alertas AS (
  -- CROSS JOIN: pega la fila de umbrales a cada préstamo
  SELECT
    p.loan_id,
    p.account_id,
    p.client_id,
    p.loan_date,
    p.amount,
    p.duration,
    p.payments,
    p.status,
    p.is_bad,
    p.avg_balance_90d,
    p.min_balance_90d,
    p.payment_to_inflow,
    p.unemployment_96,
    p.region,
    IF(p.min_balance_90d < 0, 1, 0)               AS flag_saldo_negativo,
    IF(p.avg_balance_90d < u.saldo_p25, 1, 0)     AS flag_saldo_bajo,
    IF(p.payment_to_inflow > u.carga_p75, 1, 0)   AS flag_carga_alta,
    IF(p.unemployment_96 > u.desempleo_p75, 1, 0) AS flag_desempleo_alto
  FROM berka.v_loan_profile AS p
  CROSS JOIN umbrales AS u
)
SELECT
  *,
  flag_saldo_negativo + flag_saldo_bajo + flag_carga_alta + flag_desempleo_alto
    AS total_alertas,
  CASE
    WHEN flag_saldo_negativo = 1 THEN 'Alto'
    WHEN flag_saldo_bajo + flag_carga_alta + flag_desempleo_alto >= 2 THEN 'Alto'
    WHEN flag_saldo_bajo + flag_carga_alta + flag_desempleo_alto = 1  THEN 'Medio'
    ELSE 'Bajo'
  END AS nivel_riesgo
FROM alertas;


-- 2. Validación
-- Resultado: 682 préstamos · saldo negativo 15 · saldo bajo 170
--            carga alta 170 · desempleo alto 159
-- Nota: desempleo alto tiene menos de 170 porque varios préstamos comparten
--       distrito y quedan empatados justo en el umbral.
SELECT
  COUNT(*)                 AS prestamos,
  SUM(flag_saldo_negativo) AS con_saldo_negativo,
  SUM(flag_saldo_bajo)     AS con_saldo_bajo,
  SUM(flag_carga_alta)     AS con_carga_alta,
  SUM(flag_desempleo_alto) AS con_desempleo_alto
FROM berka.vw_loan_risk_profile;


-- 3. ¿Las alertas se suman?
-- Resultado:
--   0 alertas: 333 préstamos · 19 malos ·   5.7%
--   1 alerta:  221 préstamos · 18 malos ·   8.1%
--   2 alertas:  94 préstamos · 22 malos ·  23.4%
--   3 alertas:  31 préstamos · 14 malos ·  45.2%
--   4 alertas:   3 préstamos ·  3 malos · 100.0%
-- Hallazgo: las señales se suman. Cada alerta adicional aumenta el riesgo, con
--           un salto fuerte a partir de 2 alertas (de 8.1% a 23.4%). Con 3
--           alertas, casi la mitad de los préstamos no se paga.
SELECT
  total_alertas,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct
FROM berka.vw_loan_risk_profile
GROUP BY total_alertas
ORDER BY total_alertas;


-- 4. Tasa de impago por nivel de riesgo
-- Resultado:
--   Alto:  128 préstamos (18.8%) · 39 malos · 30.5% · 51.3% de todos los impagos
--   Medio: 221 préstamos (32.4%) · 18 malos ·  8.1% · 23.7%
--   Bajo:  333 préstamos (48.8%) · 19 malos ·  5.7% · 25.0%
-- Hallazgo: el nivel Alto reúne menos de 1 de cada 5 préstamos, pero más de
--           la mitad de los impagos. Su tasa es 5.4 veces la del nivel Bajo.
SELECT
  nivel_riesgo,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * SUM(is_bad) / SUM(SUM(is_bad)) OVER (), 1) AS pct_de_todos_los_malos
FROM berka.vw_loan_risk_profile
GROUP BY nivel_riesgo
ORDER BY tasa_impago_pct DESC;


-- 5. Simulación: ¿qué habría pasado si el banco rechazaba el riesgo Alto?
-- Resultado: 128 rechazados · 39 impagos evitados · 89 buenos clientes rechazados
--            51.3% de los impagos evitados
--            tasa de impago de los préstamos aprobados: 6.7% (vs. 11.1% actual)
-- Hallazgo: con 4 reglas simples, el banco habría reducido su tasa de impago
--           en 4.4 puntos (40% menos), evitando la mitad de los impagos.
-- Costo: por cada impago evitado se rechazan ~2.3 buenos clientes (89 / 39).
--        Conviene si la pérdida de un impago (en promedio 205,002 prestados)
--        supera la ganancia que dejan ~2.3 préstamos buenos. El dataset no
--        incluye tasas de interés, así que ese cálculo queda fuera del alcance.
-- Alternativa: en lugar de rechazar, enviar el riesgo Alto a revisión manual
--        u ofrecer un monto menor (la mensualidad pesa menos en el ingreso).
SELECT
  COUNTIF(nivel_riesgo = 'Alto')                AS rechazados,
  COUNTIF(nivel_riesgo = 'Alto' AND is_bad = 1) AS malos_evitados,
  COUNTIF(nivel_riesgo = 'Alto' AND is_bad = 0) AS buenos_rechazados,
  ROUND(100 * COUNTIF(nivel_riesgo = 'Alto' AND is_bad = 1) / SUM(is_bad), 1)
    AS pct_impagos_evitados,
  ROUND(100 * SAFE_DIVIDE(
    COUNTIF(nivel_riesgo != 'Alto' AND is_bad = 1),
    COUNTIF(nivel_riesgo != 'Alto')
  ), 1) AS tasa_impago_aprobados
FROM berka.vw_loan_risk_profile;
