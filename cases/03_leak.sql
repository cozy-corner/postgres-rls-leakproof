-- 値の漏洩: 受け取った値を NOTICE で出す関数 notice_row を、LEAKPROOF にする前後で比べる。
-- 変えるのは notice_row の proleakproof だけ。ALTER FUNCTION はスーパーユーザーで行い、ROLLBACK で戻す。
-- id 40〜45 の 6 行を読む。tenant_id = id % 100 なので、テナント 42 の行は id = 42 の 1 行だけ。
SET app.tenant_id = '42';

-- 引数を連結すると textcat（非 LEAKPROOF）が挟まり notice_row を先に評価できなくなるので、2 引数で受け取る。
-- COST を小さくして、先に評価してよいときは必ずポリシーより先に並ぶようにする。
CREATE FUNCTION notice_row(tenant int, title text) RETURNS boolean
LANGUAGE plpgsql COST 0.001 AS $$
BEGIN
  RAISE NOTICE 'notice_row: tenant_id=%, title=%', tenant, title;
  RETURN true;
END $$;

\echo '=== 1. notice_row は非 LEAKPROOF'
SELECT proleakproof FROM pg_proc WHERE oid = 'notice_row(int,text)'::regprocedure;
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (COSTS OFF)
SELECT id, tenant_id, title FROM docs WHERE id BETWEEN 40 AND 45 AND notice_row(tenant_id, title);
SELECT id, tenant_id, title FROM docs WHERE id BETWEEN 40 AND 45 AND notice_row(tenant_id, title);
RESET ROLE;

\echo '=== 2. notice_row を LEAKPROOF にした（トランザクション内）'
BEGIN;
ALTER FUNCTION notice_row(int, text) LEAKPROOF;
SELECT proleakproof FROM pg_proc WHERE oid = 'notice_row(int,text)'::regprocedure;
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (COSTS OFF)
SELECT id, tenant_id, title FROM docs WHERE id BETWEEN 40 AND 45 AND notice_row(tenant_id, title);
SELECT id, tenant_id, title FROM docs WHERE id BETWEEN 40 AND 45 AND notice_row(tenant_id, title);
ROLLBACK;
