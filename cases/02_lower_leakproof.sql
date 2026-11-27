-- 原因の切り分け: 01_basic の 4 (app_user / lower(title) =) と同じクエリを、
-- lower だけを LEAKPROOF にする前後で比べる。変えるのは lower の proleakproof だけ。
-- ALTER FUNCTION はスーパーユーザーで行い、ROLLBACK で戻す。
SET app.tenant_id = '42';

\echo '=== 1. 変更前: lower は非 LEAKPROOF'
SELECT proleakproof FROM pg_proc WHERE oid = 'lower(text)'::regprocedure;
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs WHERE lower(title) = 'title-42';
RESET ROLE;

\echo '=== 2. 変更後: lower だけ LEAKPROOF（トランザクション内）'
BEGIN;
ALTER FUNCTION lower(text) LEAKPROOF;
SELECT proleakproof FROM pg_proc WHERE oid = 'lower(text)'::regprocedure;
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT id FROM docs WHERE lower(title) = 'title-42';
ROLLBACK;

\echo '=== 3. ROLLBACK 後: lower が非 LEAKPROOF に戻っている'
SELECT current_user, proleakproof FROM pg_proc WHERE oid = 'lower(text)'::regprocedure;
