-- 100 テナント × 1万行 = 100万行。1テナントから見えるのは全体の 1%。
CREATE TABLE docs (
  id        bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  tenant_id int    NOT NULL,
  title     text   NOT NULL
);

INSERT INTO docs (tenant_id, title)
SELECT g % 100, 'title-' || g
FROM generate_series(1, 1000000) g;

CREATE INDEX docs_tenant_idx      ON docs (tenant_id);
CREATE INDEX docs_title_idx       ON docs (title);
CREATE INDEX docs_lower_title_idx ON docs (lower(title));

ANALYZE docs;

ALTER TABLE docs ENABLE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON docs
  USING (tenant_id = current_setting('app.tenant_id')::int);

CREATE ROLE app_user LOGIN NOBYPASSRLS;
GRANT SELECT ON docs TO app_user;
