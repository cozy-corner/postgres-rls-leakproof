-- 基本ケース: LEAKPROOF の演算子 (title =) と非 LEAKPROOF の関数 (lower(title) =) を、
-- RLS を迂回するロール (postgres) と RLS が効くロール (app_user) の 2×2 で比べる。
-- 'title-42' は tenant_id = 42 の行なので、app_user でも 1 行返る。
SET app.tenant_id = '42';

SELECT p.oid::regprocedure, p.proleakproof
FROM pg_proc p
WHERE p.oid IN ('texteq(text,text)'::regprocedure, 'lower(text)'::regprocedure);

\echo '=== 1. postgres / title ='
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs WHERE title = 'title-42';

\echo '=== 2. postgres / lower(title) ='
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs WHERE lower(title) = 'title-42';

SET ROLE app_user;

\echo '=== 3. app_user / title ='
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs WHERE title = 'title-42';

\echo '=== 4. app_user / lower(title) ='
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs WHERE lower(title) = 'title-42';

RESET ROLE;
