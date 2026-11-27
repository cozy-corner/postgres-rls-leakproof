-- 結合条件: 招待 (invitations) のメールアドレスを、既存ユーザー (users) と突き合わせる。
-- users には docs と同じテナント分離の RLS を掛け、invitations には掛けない。
-- 結合条件が LEAKPROOF なら、users 側をパラメータ付き Index Scan（外側の値でインデックスを引く）にできるかを見る。
-- 招待 3 件のうち、テナント 42 のユーザーに当たるのは user42 と user142 の 2 件。user7 はテナント 7。
SET app.tenant_id = '42';

CREATE TABLE users (
  id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tenant_id int  NOT NULL,
  email     text NOT NULL
);
INSERT INTO users (tenant_id, email)
SELECT g % 100, 'user' || g || '@example.com'
FROM generate_series(1, 100000) g;
CREATE INDEX users_tenant_idx      ON users (tenant_id);
CREATE INDEX users_email_idx       ON users (email);
CREATE INDEX users_lower_email_idx ON users (lower(email));
ANALYZE users;
ALTER TABLE users ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON users
  USING (tenant_id = current_setting('app.tenant_id')::int);
GRANT SELECT ON users TO app_user;

CREATE TABLE invitations (
  id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  email text NOT NULL
);
INSERT INTO invitations (email)
VALUES ('user42@example.com'), ('user142@example.com'), ('user7@example.com');
ANALYZE invitations;
GRANT SELECT ON invitations TO app_user;

SELECT p.oid::regprocedure, p.proleakproof
FROM pg_proc p
WHERE p.oid IN ('texteq(text,text)'::regprocedure, 'lower(text)'::regprocedure);

\echo '=== 1. postgres / users.email = invitations.email'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT users.id FROM invitations JOIN users ON users.email = invitations.email;

\echo '=== 2. postgres / lower(users.email) = invitations.email'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT users.id FROM invitations JOIN users ON lower(users.email) = invitations.email;

SET ROLE app_user;

\echo '=== 3. app_user / users.email = invitations.email'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT users.id FROM invitations JOIN users ON users.email = invitations.email;

\echo '=== 4. app_user / lower(users.email) = invitations.email'
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT users.id FROM invitations JOIN users ON lower(users.email) = invitations.email;

RESET ROLE;

\echo '=== 5. app_user / lower(users.email) = invitations.email / lower だけ LEAKPROOF（トランザクション内）'
BEGIN;
ALTER FUNCTION lower(text) LEAKPROOF;
SELECT proleakproof FROM pg_proc WHERE oid = 'lower(text)'::regprocedure;
SET ROLE app_user;
SELECT current_user, rolbypassrls FROM pg_roles WHERE rolname = current_user;
EXPLAIN (ANALYZE, COSTS OFF, TIMING OFF, SUMMARY OFF, BUFFERS OFF)
SELECT users.id FROM invitations JOIN users ON lower(users.email) = invitations.email;
ROLLBACK;
