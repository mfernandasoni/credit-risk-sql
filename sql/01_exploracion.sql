#Cuántas filas tiene cada tabla
SELECT 'account' AS tabla, COUNT(*) AS filas FROM berka.account
UNION ALL SELECT 'client',   COUNT(*) FROM berka.client
UNION ALL SELECT 'disp',     COUNT(*) FROM berka.disp
UNION ALL SELECT 'loan',     COUNT(*) FROM berka.loan
UNION ALL SELECT 'trans',    COUNT(*) FROM berka.trans
UNION ALL SELECT 'card',     COUNT(*) FROM berka.card
UNION ALL SELECT 'order',    COUNT(*) FROM `berka.order`
UNION ALL SELECT 'district', COUNT(*) FROM berka.district
ORDER BY filas DESC;

#Como sse reparten los prestamos
SELECT
  status,
  CASE WHEN status IN ('A','C') THEN 'bueno' ELSE 'malo' END AS calidad,
  COUNT(*) AS prestamos,
  ROUND(100 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct
FROM berka.loan
GROUP BY status
ORDER BY status;

#¿Cada cuenta tiene un solo préstamo?
SELECT
  COUNT(*)                   AS prestamos,
  COUNT(DISTINCT loan_id)    AS loan_ids_unicos,
  COUNT(DISTINCT account_id) AS cuentas_con_prestamo
FROM berka.loan;

#Cómo se conectan clientes y cuentas
SELECT type, COUNT(*) AS registros
FROM berka.disp
GROUP BY type;

#Rango de fechas y valores vacíos en transacciones
SELECT
  MIN(date) AS primera_fecha,
  MAX(date) AS ultima_fecha,
  COUNTIF(IFNULL(TRIM(operation), '') = '') AS operation_vacia,
  COUNTIF(IFNULL(TRIM(k_symbol), '') = '')  AS k_symbol_vacio,
  COUNT(*) AS total
FROM berka.trans;
