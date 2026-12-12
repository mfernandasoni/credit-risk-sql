-- ============================================================
-- 03 · Tasa de impago por características del préstamo
-- Proyecto: Credit Risk Analysis – Retail Bank (SQL)
-- Herramienta: Google BigQuery (Sandbox)
--
-- Pregunta: ¿los préstamos más grandes, más largos o con mensualidades
--           más altas se pagan peor?
-- Métrica: tasa de impago = AVG(is_bad) (is_bad = 1 para status B y D).
-- Referencia: tasa base de impago = 11.1% (76 de 682 préstamos).
-- vs_promedio_pts: diferencia en puntos porcentuales contra la tasa base;
--                  positivo = más riesgo que el promedio.
--
-- Limitación: solo hay 76 préstamos malos (~19 por cuartil). Diferencias
-- de 2–3 puntos pueden deberse al azar; se interpretan solo diferencias
-- grandes o tendencias consistentes.
-- ============================================================


-- 1. Perfil promedio de préstamos buenos vs. malos
-- Resultado:
--   bueno: 606 préstamos · monto 144,689 · mensualidad 4,048 · plazo 36.3 meses
--   malo:   76 préstamos · monto 205,002 · mensualidad 5,331 · plazo 37.7 meses
-- Hallazgo: los préstamos malos son 42% más grandes y su mensualidad es 32%
--           más alta; el plazo es prácticamente igual.
SELECT
  IF(is_bad = 1, 'malo', 'bueno') AS calidad,
  COUNT(*)                 AS prestamos,
  ROUND(AVG(amount))       AS monto_promedio,
  ROUND(AVG(payments))     AS mensualidad_promedio,
  ROUND(AVG(duration), 1)  AS plazo_promedio_meses
FROM berka.v_loan
GROUP BY calidad;


-- 2. Tasa de impago por plazo
-- Resultado:
--   12 meses: 8.4% (-2.7) · 24: 12.3% (+1.2) · 36: 11.5% (+0.4)
--   48: 11.6% (+0.5)      · 60: 11.7% (+0.6)
-- Hallazgo: el plazo no explica el impago. Solo los préstamos a 12 meses
--           están algo por debajo del promedio (11 malos), una diferencia
--           que con esta muestra puede ser casualidad.
SELECT
  duration AS plazo_meses,
  COUNT(*) AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM berka.v_loan
GROUP BY duration
ORDER BY duration;


-- 3. Tasa de impago por monto (cuartiles)
-- NTILE(4) reparte los préstamos, ordenados por monto, en 4 grupos de igual tamaño.
-- Resultado:
--   Q1 (4,980–66,696):     7.6% (-3.5)
--   Q2 (66,840–117,024):   7.6% (-3.5)
--   Q3 (117,420–210,744):  9.4% (-1.7)
--   Q4 (212,400–590,820): 20.0% (+8.9)
-- Hallazgo: el riesgo se concentra en el cuartil más alto. Los préstamos
--           de más de ~212 mil tienen una tasa de impago casi 3 veces mayor
--           que los de Q1 y Q2, y reúnen 34 de los 76 préstamos malos (45%).
WITH cuartiles AS (
  SELECT
    *,
    NTILE(4) OVER (ORDER BY amount) AS cuartil_monto
  FROM berka.v_loan
)
SELECT
  cuartil_monto,
  MIN(amount) AS monto_min,
  MAX(amount) AS monto_max,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM cuartiles
GROUP BY cuartil_monto
ORDER BY cuartil_monto;


-- 4. Tasa de impago por mensualidad (cuartiles)
-- Resultado:
--   Q1 (304–2,477):    5.3% (-5.9)
--   Q2 (2,477–3,937):  8.8% (-2.4)
--   Q3 (3,943–5,814): 11.2% ( 0.0)
--   Q4 (5,814–9,910): 19.4% (+8.3)
-- Hallazgo: es la señal más clara del análisis. La tasa de impago sube de
--           forma constante en cada cuartil, y en Q4 es 3.7 veces la de Q1.
--           Lo que más pesa no es cuánto se pidió ni a qué plazo, sino cuánto
--           paga el cliente cada mes.
-- Siguiente pregunta: una mensualidad de 5,800 puede ser poco o mucho según
--           los ingresos del cliente → se analiza en 04_comportamiento_previo.sql.
WITH cuartiles AS (
  SELECT
    *,
    NTILE(4) OVER (ORDER BY payments) AS cuartil_mensualidad
  FROM berka.v_loan
)
SELECT
  cuartil_mensualidad,
  MIN(payments) AS mensualidad_min,
  MAX(payments) AS mensualidad_max,
  COUNT(*)      AS prestamos,
  SUM(is_bad)   AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM cuartiles
GROUP BY cuartil_mensualidad
ORDER BY cuartil_mensualidad;
