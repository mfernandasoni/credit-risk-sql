-- ============================================================
-- 01 · Exploración inicial del dataset Berka
-- Proyecto: Credit Risk Analysis – Retail Bank (SQL)
-- Herramienta: Google BigQuery (Sandbox)
-- Objetivo: entender el tamaño de cada tabla, cómo se relacionan
--           y qué problemas de calidad traen los datos.
-- ============================================================


-- 1. Cuántas filas tiene cada tabla
-- Resultado: trans 1,056,320 · order 6,471 · client 5,369 · disp 5,369
--            account 4,500 · card 892 · loan 682 · district 77
-- Nota: `order` va entre comillas invertidas porque es palabra reservada de SQL.
SELECT 'account' AS tabla, COUNT(*) AS filas FROM berka.account
UNION ALL SELECT 'client',   COUNT(*) FROM berka.client
UNION ALL SELECT 'disp',     COUNT(*) FROM berka.disp
UNION ALL SELECT 'loan',     COUNT(*) FROM berka.loan
UNION ALL SELECT 'trans',    COUNT(*) FROM berka.trans
UNION ALL SELECT 'card',     COUNT(*) FROM berka.card
UNION ALL SELECT 'order',    COUNT(*) FROM `berka.order`
UNION ALL SELECT 'district', COUNT(*) FROM berka.district
ORDER BY filas DESC;


-- 2. Cómo se reparten los préstamos por estado
-- A = terminado y pagado · B = terminado sin pagar
-- C = vigente al corriente · D = vigente con deuda
-- Resultado: A 203 (29.8%) · B 31 (4.5%) · C 403 (59.1%) · D 45 (6.6%)
--            76 de 682 préstamos son malos (B + D): tasa base de impago = 11.1%
SELECT
  status,
  CASE WHEN status IN ('A', 'C') THEN 'bueno' ELSE 'malo' END AS calidad,
  COUNT(*) AS prestamos,
  ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct
FROM berka.loan
GROUP BY status
ORDER BY status;


-- 3. ¿Cada cuenta tiene un solo préstamo?
-- Resultado: 682 préstamos = 682 loan_id únicos = 682 cuentas.
--            Cada cuenta tiene como máximo un préstamo, así que unir loan con
--            account no duplica filas.
SELECT
  COUNT(*)                   AS prestamos,
  COUNT(DISTINCT loan_id)    AS loan_ids_unicos,
  COUNT(DISTINCT account_id) AS cuentas_con_prestamo
FROM berka.loan;


-- 4. Cómo se conectan clientes y cuentas (tabla disp)
-- OWNER = titular de la cuenta · DISPONENT = usuario autorizado
-- Resultado: OWNER 4,500 · DISPONENT 869
--            Hay exactamente un titular por cuenta (4,500 = 4,500 cuentas).
-- Decisión: para el perfil del cliente que pidió el préstamo se usa solo el OWNER.
SELECT
  type,
  COUNT(*) AS registros
FROM berka.disp
GROUP BY type;


-- 5. Rango de fechas y valores vacíos en transacciones
-- Resultado: fechas de 930101 a 981231 (1993 a 1998), guardadas como números YYMMDD.
--            operation vacía: 183,114 (17.3%) · k_symbol vacío: 535,314 (50.7%)
-- Decisión: las fechas se convierten a DATE en la limpieza (02_limpieza.sql) y
--           los vacíos se etiquetan como 'sin_categoria' en lugar de eliminarse,
--           porque son transacciones válidas sin categoría asignada.
SELECT
  MIN(date) AS primera_fecha,
  MAX(date) AS ultima_fecha,
  COUNTIF(IFNULL(TRIM(operation), '') = '') AS operation_vacia,
  COUNTIF(IFNULL(TRIM(k_symbol), '') = '')  AS k_symbol_vacio,
  COUNT(*) AS total
FROM berka.trans;
