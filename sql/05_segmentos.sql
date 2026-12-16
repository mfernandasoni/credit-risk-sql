-- ============================================================
-- 05 · Perfil del cliente y entorno económico
-- Proyecto: Credit Risk Analysis – Retail Bank (SQL)
-- Herramienta: Google BigQuery (Sandbox)
--
-- Pregunta: ¿la edad, el género, tener tarjeta o el entorno económico del
--           distrito influyen en el impago?
-- Marco: completa las "5 C del crédito" con características de la persona y
--        Conditions (entorno económico del distrito).
-- Referencia: tasa base de impago = 11.1% (76 de 682).
-- ============================================================


-- 1. Vista: perfil completo de cada préstamo
-- - Un solo cliente por préstamo: el titular (OWNER), sin duplicar filas.
-- - Edad exacta al momento del préstamo: días / 365.25 (considera bisiestos).
--   DATE_DIFF(..., YEAR) solo resta años de calendario y sobreestima la edad.
-- - La tarjeta solo cuenta si se emitió ANTES del préstamo (evita data leakage).
-- - Se usa el distrito donde vive el cliente, no el de la sucursal de la cuenta.
CREATE OR REPLACE VIEW berka.v_loan_profile AS
SELECT
  b.*,
  c.client_id,
  c.gender,
  CAST(FLOOR(DATE_DIFF(b.loan_date, c.birth_date, DAY) / 365.25) AS INT64) AS age_at_loan,
  IFNULL(cd.card_type, 'none')  AS card_before_loan,
  dt.district_name,
  dt.region,
  dt.avg_salary,
  dt.unemployment_96,
  dt.crimes_per_1000_96,
  dt.urban_ratio_pct
FROM berka.v_loan_behavior AS b
JOIN berka.disp AS d
  ON  d.account_id = b.account_id
  AND d.type = 'OWNER'
JOIN berka.v_client AS c
  ON c.client_id = d.client_id
LEFT JOIN berka.v_card AS cd
  ON  cd.disp_id = d.disp_id
  AND cd.issued_date < b.loan_date
LEFT JOIN berka.v_district AS dt
  ON dt.district_id = c.district_id;


-- 2. Validación
-- Resultado: 682 préstamos = 682 únicos (los joins no duplicaron filas)
--            0 sin edad · 0 sin distrito · edad de 13 a 61 años.
-- Alerta de calidad: una edad mínima de 13 años no es realista para el
-- titular de un préstamo; se revisa en la consulta 2b.
SELECT
  COUNT(*)                     AS prestamos,
  COUNT(DISTINCT loan_id)      AS prestamos_unicos,
  COUNTIF(age_at_loan IS NULL) AS sin_edad,
  COUNTIF(region IS NULL)      AS sin_distrito,
  MIN(age_at_loan)             AS edad_min,
  MAX(age_at_loan)             AS edad_max
FROM berka.v_loan_profile;

-- 2b. Titulares menores de 18 años
-- Resultado: 30 préstamos (4.4%) con titulares de 13 a 17 años; 2 de ellos
--            son malos (6.7%), por debajo de la tasa base.
-- Decisión: se conservan y se documentan como limitación del dataset. No es
--   posible verificar la causa (podría deberse a la anonimización de los
--   datos), la edad no explica el impago (consulta 3) y eliminarlos reduciría
--   una muestra que ya es pequeña sin cambiar las conclusiones.
SELECT
  loan_id,
  client_id,
  age_at_loan,
  amount,
  status
FROM berka.v_loan_profile
WHERE age_at_loan < 18
ORDER BY age_at_loan;


-- 3. Tasa de impago por edad
-- Resultado: <30: 11.1% · 30–39: 11.8% · 40–49: 10.1% · 50+: 11.5%
-- Hallazgo: la edad no explica el impago (todas las tasas a ±1 punto del promedio).
SELECT
  CASE
    WHEN age_at_loan < 30 THEN '1. Menos de 30'
    WHEN age_at_loan < 40 THEN '2. 30 a 39'
    WHEN age_at_loan < 50 THEN '3. 40 a 49'
    ELSE                       '4. 50 o más'
  END AS grupo_edad,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM berka.v_loan_profile
GROUP BY grupo_edad
ORDER BY grupo_edad;


-- 4. Tasa de impago por género
-- Resultado: M 10.5% (35 de 334) · F 11.8% (41 de 348)
-- Hallazgo: el género no explica el impago (diferencia de ~4 préstamos).
SELECT
  gender,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM berka.v_loan_profile
GROUP BY gender;


-- 5. Tasa de impago por tarjeta emitida antes del préstamo
-- Resultado: none 11.8% (76 de 646) · classic 0 de 28 · junior 0 de 5 · gold 0 de 3
-- Hallazgo: ninguno de los 36 clientes con tarjeta dejó de pagar; los 76
--           impagos son de clientes sin tarjeta. Con la tasa base se esperarían
--           ~4 impagos entre ellos. Muestra pequeña: tener tarjeta podría
--           reflejar una relación más larga o solvente con el banco, no ser la causa.
SELECT
  card_before_loan,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM berka.v_loan_profile
GROUP BY card_before_loan
ORDER BY prestamos DESC;


-- 6. Tasa de impago por región
-- Resultado: north Moravia 16.2% (19/117) · south Bohemia 14.8% (9/61)
--            west Bohemia 14.3% (8/56) · central Bohemia 11.5% (10/87)
--            south Moravia 11.3% (15/133) · east Bohemia 9.2% (8/87)
--            Prague 7.6% (6/79) · north Bohemia 1.6% (1/62)
-- Hallazgo: hay variación entre regiones (de 1.6% a 16.2%), pero con pocos
--           préstamos por región; la consulta 7 explica mejor el efecto regional.
SELECT
  region,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM berka.v_loan_profile
GROUP BY region
ORDER BY tasa_impago_pct DESC;


-- 7. Tasa de impago por desempleo del distrito (cuartiles)
-- Resultado:
--   Q1 (0.43–1.96%): 7.6% (-3.5) · Q2 (1.96–3.49%): 9.9% (-1.2)
--   Q3 (3.49–4.79%): 12.9% (+1.8) · Q4 (4.79–9.4%): 14.1% (+3.0)
-- Hallazgo: la tasa de impago sube de forma constante con el desempleo del
--           distrito; en Q4 es 1.9 veces la de Q1. Es un efecto real pero
--           moderado, mucho menor que el del comportamiento de la cuenta.
-- Nota: varios préstamos comparten distrito (mismo valor); NTILE reparte los
--       empates entre cuartiles vecinos, por eso 4.79 aparece en Q3 y Q4.
WITH cuartiles AS (
  SELECT
    *,
    NTILE(4) OVER (ORDER BY unemployment_96) AS cuartil_desempleo
  FROM berka.v_loan_profile
)
SELECT
  cuartil_desempleo,
  MIN(unemployment_96) AS desempleo_min,
  MAX(unemployment_96) AS desempleo_max,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM cuartiles
GROUP BY cuartil_desempleo
ORDER BY cuartil_desempleo;


-- 8. Tasa de impago por salario promedio del distrito (cuartiles)
-- Resultado: Q1 11.7% · Q2 9.9% · Q3 11.8% · Q4 11.2%
-- Hallazgo: el salario del distrito no explica el impago (sin tendencia).
--           Lo que importa es el ingreso del propio cliente (sesión 5), no el
--           promedio de su zona.
WITH cuartiles AS (
  SELECT
    *,
    NTILE(4) OVER (ORDER BY avg_salary) AS cuartil_salario
  FROM berka.v_loan_profile
)
SELECT
  cuartil_salario,
  MIN(avg_salary) AS salario_min,
  MAX(avg_salary) AS salario_max,
  COUNT(*)    AS prestamos,
  SUM(is_bad) AS malos,
  ROUND(100 * AVG(is_bad), 1) AS tasa_impago_pct,
  ROUND(100 * AVG(is_bad) - 100 * (SELECT AVG(is_bad) FROM berka.v_loan), 1)
    AS vs_promedio_pts
FROM cuartiles
GROUP BY cuartil_salario
ORDER BY cuartil_salario;
