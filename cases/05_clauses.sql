-- WHERE 以外の句: 非 LEAKPROOF の lower() を SELECT 句・ORDER BY・HAVING・window 関数に書いたとき、
-- RLS が効くロール (app_user) で計画が変わるかを、RLS を迂回するロール (postgres) と比べる。
SET app.tenant_id = '42';

\echo '=== 1. SELECT 句 / app_user'
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id, lower(title) FROM docs WHERE title = 'title-42';
RESET ROLE;

\echo '=== 2. ORDER BY / postgres'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs ORDER BY lower(title) LIMIT 5;

\echo '=== 3. ORDER BY / app_user'
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs ORDER BY lower(title) LIMIT 5;
RESET ROLE;

\echo '=== 4. HAVING（集計関数なし）/ postgres'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT title, count(*) FROM docs GROUP BY title HAVING lower(title) = 'title-42';

\echo '=== 5. HAVING（集計関数なし）/ app_user'
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT title, count(*) FROM docs GROUP BY title HAVING lower(title) = 'title-42';

\echo '=== 6. HAVING（集計関数あり）/ app_user'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT tenant_id, count(*) FROM docs GROUP BY tenant_id HAVING count(*) > 1;

\echo '=== 7. window 関数 / app_user'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id, row_number() OVER (ORDER BY lower(title)) FROM docs WHERE title = 'title-42';
RESET ROLE;

\echo '=== 8. window 関数のサブクエリの外側の条件 / postgres'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT * FROM (SELECT id, title, count(*) OVER (PARTITION BY title) AS n FROM docs) s
WHERE lower(title) = 'title-42';

\echo '=== 9. window 関数のサブクエリの外側の条件 / app_user'
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT * FROM (SELECT id, title, count(*) OVER (PARTITION BY title) AS n FROM docs) s
WHERE lower(title) = 'title-42';
RESET ROLE;
