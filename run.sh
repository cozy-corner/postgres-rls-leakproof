#!/usr/bin/env bash
# 使い方: ./run.sh cases/01_basic.sql
# 毎回コンテナを作り直し、setup.sql → 指定ケースを流して results/<ケース名>.out に書き出す。
set -euo pipefail
cd "$(dirname "$0")"

IMAGE=postgres:18@sha256:64c8b0d31e4ab6ea665e8426ea406a94bf52de3c05b3a4a8bf713704eefa9328
NAME=rls-leakproof
CASE=$1
OUT=results/$(basename "$CASE" .sql).out

docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" -e POSTGRES_PASSWORD=postgres "$IMAGE" >/dev/null
# 初期化中の一時サーバーは unix ソケットでしか待ち受けないので、TCP で本番サーバーの起動を待つ。
until docker exec "$NAME" pg_isready -h 127.0.0.1 -U postgres -q; do sleep 1; done

psql() { docker exec -i "$NAME" psql -U postgres -X -q -v ON_ERROR_STOP=1 "$@"; }

psql < setup.sql >/dev/null
mkdir -p results
{
  echo "-- case: $CASE"
  echo "-- image: $IMAGE"
  psql -Atc 'select version()'
  # NOTICE は stderr に出る。docker exec の外で混ぜると stdout との順序が崩れるので、コンテナ内で混ぜる。
  docker exec -i "$NAME" sh -c 'psql -U postgres -X -q -v ON_ERROR_STOP=1 --echo-queries 2>&1' < "$CASE"
} > "$OUT"
echo "wrote $OUT"
