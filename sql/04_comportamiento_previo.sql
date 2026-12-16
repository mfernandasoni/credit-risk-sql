-- ============================================================
-- 04 · Comportamiento de la cuenta antes del préstamo
-- Proyecto: Credit Risk Analysis – Retail Bank (SQL)
-- Herramienta: Google BigQuery (Sandbox)
--
-- Pregunta: ¿cómo manejaba su dinero el cliente antes de pedir el préstamo?
--           ¿Hay señales de alerta que el banco pudo ver a tiempo?
-- Marco: 3 de las "5 C del crédito":
--   Capacity  → mensualidad vs. ingresos (payment_to_inflow)
--   Character → saldos negativos antes del préstamo
--   Capital   → saldo promedio de la cuenta
--
-- Decisión clave (evitar data leakage): solo se usan transacciones ANTERIORES
-- a la fecha del préstamo. Las posteriores reflejan el impago en sí (causa y
-- efecto mezclados) y no estaban disponibles cuando el banco decidió prestar.
-- Ventana: 90 días antes del préstamo.
-- Referencia: tasa base de impago = 11.1% (76 de 682).
-- ============================================================


-- 1. ¿Cuánto historial tiene cada cuenta antes del préstamo?
-- Resultado: mínimo 102 días · promedio 398 · máximo 697
--            0 cuentas con menos de 90 días.
-- Decisión: la ventana de 90 días es justa para todos los préstamos.
SELECT
  MIN(DATE_DIFF(l.loan_date, a.open_date, DAY))          AS min_dias,
  ROUND(AVG(DATE_DIFF(l.loan_date, a.open_date, DAY)))   AS promedio_dias,
  MAX(DATE_DIFF(l.loan_date, a.open_date, DAY))          AS max_dias,
  COUNTIF(DATE_DIFF(l.loan_date, a.open_date, DAY) < 90) AS cuentas_con_menos_de_90_dias
FROM berka.v_loan AS l
JOIN berka.v_account AS a
  ON l.account_id = a.account_id;


-- 2. Vista: una fila por préstamo con su comportamiento en los 90 días previos
-- - Join con rango de fechas: misma cuenta y transacción entre 90 días antes
--   y el día anterior al préstamo.
-- - LEFT JOIN para no perder préstamos sin transacciones en la ventana.
-- - Agregación condicional (COUNTIF, SUM(IF())): todos los indicadores en una
--   sola pasada sobre ~1 millón de transacciones (optimización).
-- - payment_to_inflow: mensualidad / ingreso mensual promedio
--   (0.40 = la mensualidad equivale al 40% de lo que entra al mes).
-- Limitación: avg_balance_90d promedia el saldo por transacción, no por día.
CREATE OR REPLACE VIEW berka.v_loan_behavior AS
SELECT
  l.loan_id,
  l.account_id,
  l.loan_date,
  l.amount,
  l.duration,
  l.payments,
  l.status,
  l.is_bad,
  COUNT(t.trans_id)                          AS n_trans_90d,
  ROUND(AVG(t.balance))                      AS avg_balance_90d,
  MIN(t.balance)                             AS min_balance_90d,
  COUNTIF(t.balance < 0)                     AS negative_balance_trans_90d,
  COUNTIF(t.k_symbol = 'penalty_interest')   AS penalty_interest_90d,
  ROUND(SUM(IF(t.trans_type = 'credit', t.amount, 0)) / 3) AS monthly_inflow_90d,
  ROUND(SUM(IF(t.trans_type = 'debit',  t.amount, 0)) / 3) AS monthly_outflow_90d,
  ROUND(SAFE_DIVIDE(
    l.payments,
    SUM(IF(t.trans_type = 'credit', t.amount, 0)) / 3
  ), 2)                                      AS payment_to_inflow
FROM berka.v_loan AS l
LEFT JOIN berka.v_trans AS t
  ON  t.account_id = l.account_id
  AND t.trans_date <  l.loan_date
  AND t.trans_date >= DATE_SUB(l.loan_date, INTERVAL 90 DAY)
GROUP BY
  l.loan_id, l.account_id, l.loan_date, l.amount,
  l.duration, l.payments, l.status, l.is_bad;


-- 3. Validación de la vista
-- Resultado: 682 préstamos · 0 sin transacciones · 20.7 transacciones
--            promedio en 90 días · 0 sin ratio.
SELECT
  COUNT(*)                           AS prestamos,
  COUNTIF(n_trans_90d = 0)           AS sin_transacciones,
  ROUND(AVG(n_trans_90d), 1)         AS trans_promedio_90d,
  COUNTIF(payment_to_inflow IS NULL) AS sin_ratio
FROM berka.v_loan_behavior;


-- 4. Perfil de comportamiento: buenos vs. malos
-- Resultado:
--   bueno: saldo prom. 44,928 · saldo mín. 25,050 · 0.0% con saldo negativo
--          ingreso mensual 29,291 · mensualidad/ingreso 0.19
--   malo:  saldo prom. 30,381 · saldo mín. 11,491 · 19.7% con saldo negativo
--          ingreso mensual 24,572 · mensualidad/ingreso 7.0 (*)
-- Hallazgo: los clientes que no pagaron tenían 32% menos saldo promedio,
--           menos de la mitad de saldo mínimo y 16% menos ingresos.
-- (*) El promedio de 7.0 está distorsionado por valores extremos
--     (máximo 446.81); ver consulta 8, que usa la mediana.
SELECT
  IF(is_bad = 1, 'malo', 'bueno')          AS calidad,
  COUNT(*)                                 AS prestamos,
  ROUND(AVG(avg_balance_90d))              AS saldo_promedio,
  ROUND(AVG(min_balance_90d))              AS saldo_minimo_promedio,
  ROUND(100 * AVG(IF(min_balance_90d < 0, 1, 0)), 1) AS pct_con_saldo_negativo,
  ROUND(AVG(monthly_inflow_90d))           AS ingreso_mensual,
  ROUND(AVG(payment_to_inflow), 2)         AS mensualidad_vs_ingreso
FROM berka.v_loan_behavior
GROUP BY calidad;


-- 5. Tasa de impago según si la cuenta estuvo en negativo
-- Resultado:
--   nunca en negativo:  667 préstamos · 61 malos · 9.1% (-2.0)
--   estuvo en negativo:  15 préstamos · 15 malos · 100% (+88.9)
-- Hallazgo: los 15 clientes cuya cuenta estuvo en saldo negativo en los
--           90 días previos NO pagaron su préstamo (15 de 15). Es una señal
--           de alerta sin falsos positivos que detecta el 20% de los impagos.
--           Muestra pequeña (15 casos), pero la diferencia es contundente.
SELECT
  IF(min_balance_90d < 0, 'estuvo en negativo', 'nunca en negativo') AS historial,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM berka.v_loan_behavior
GROUP BY historial;


-- 6. Tasa de impago por carga de la mensualidad (cuartiles de payment_to_inflow)
-- Resultado:
--   Q1 (0.01–0.10):    4.7% (-6.5)
--   Q2 (0.10–0.14):    7.0% (-4.1)
--   Q3 (0.14–0.20):   11.2% ( 0.0)
--   Q4 (0.21–446.81): 21.8% (+10.6)
-- Hallazgo: cuando la mensualidad supera ~21% del ingreso mensual, la tasa
--           de impago es 4.6 veces la de Q1. La tendencia es más marcada que
--           con la mensualidad sola (3.7 veces en 03_tasa_impago.sql): lo que
--           predice el impago es la capacidad de pago, no el monto absoluto.
WITH cuartiles AS (
  SELECT
    *,
    NTILE(4) OVER (ORDER BY payment_to_inflow) AS cuartil_carga
  FROM berka.v_loan_behavior
  WHERE payment_to_inflow IS NOT NULL
)
SELECT
  cuartil_carga,
  MIN(payment_to_inflow) AS carga_min,
  MAX(payment_to_inflow) AS carga_max,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM cuartiles
GROUP BY cuartil_carga
ORDER BY cuartil_carga;


-- 7. Tasa de impago por saldo promedio (cuartiles)
-- Resultado:
--   Q1 (-4,612–29,498):  25.1% (+14.0)  · 43 malos
--   Q2 (29,535–41,396):   8.2% (-3.0)
--   Q3 (41,406–56,037):   6.5% (-4.7)
--   Q4 (56,047–92,493):   4.7% (-6.4)
-- Hallazgo: es la señal individual más fuerte del proyecto. Las cuentas con
--           saldo promedio menor a ~29,500 concentran 43 de los 76 impagos
--           (57%) y su tasa es 5.3 veces la de las cuentas con más saldo.
WITH cuartiles AS (
  SELECT
    *,
    NTILE(4) OVER (ORDER BY avg_balance_90d) AS cuartil_saldo
  FROM berka.v_loan_behavior
  WHERE avg_balance_90d IS NOT NULL
)
SELECT
  cuartil_saldo,
  MIN(avg_balance_90d) AS saldo_min,
  MAX(avg_balance_90d) AS saldo_max,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM cuartiles
GROUP BY cuartil_saldo
ORDER BY cuartil_saldo;


-- 8. Valores extremos en payment_to_inflow
-- El promedio de 7.0 en préstamos malos (consulta 4) no es creíble: implicaría
-- mensualidades de 7 veces el ingreso. Se revisan los casos extremos y se
-- usa la mediana, que no se distorsiona con valores atípicos.
--
-- Resultado 8a: los 3 casos más extremos son préstamos malos de cuentas que
--   casi no recibieron ingresos en los 90 días previos (9, 148 y 332 al mes)
--   contra mensualidades de 4,200–5,700. 7 de los 10 casos con mayor carga
--   son préstamos malos.
-- Resultado 8b:
--   bueno: mediana 0.14 · promedio 0.19 · 5 con mensualidad > ingreso
--   malo:  mediana 0.18 · promedio 7.0  · 9 con mensualidad > ingreso
-- Decisión: los valores extremos NO son errores (son cuentas reales sin
--   ingresos), así que se conservan, pero para comparar grupos se reporta la
--   mediana. Con la mediana, la carga típica de un préstamo malo es 29% mayor
--   (0.18 vs. 0.14), una diferencia creíble frente al 7.0 del promedio.
-- Hallazgo adicional: de los 14 préstamos cuya mensualidad superaba el ingreso
--   mensual, 9 no se pagaron (64%, casi 6 veces la tasa base).

-- 8a. Los 10 préstamos con mayor carga
SELECT
  loan_id,
  is_bad,
  payments,
  monthly_inflow_90d,
  n_trans_90d,
  payment_to_inflow
FROM berka.v_loan_behavior
ORDER BY payment_to_inflow DESC
LIMIT 10;

-- 8b. Mediana de la carga: buenos vs. malos
SELECT
  IF(is_bad = 1, 'malo', 'bueno')                     AS calidad,
  APPROX_QUANTILES(payment_to_inflow, 100)[OFFSET(50)] AS mediana_carga,
  ROUND(AVG(payment_to_inflow), 2)                    AS promedio_carga,
  COUNTIF(payment_to_inflow > 1)                      AS mensualidad_mayor_que_ingreso
FROM berka.v_loan_behavior
GROUP BY calidad;
