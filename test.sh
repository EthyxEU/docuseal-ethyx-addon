#!/usr/bin/env bash
# Local test of the ETHYX DocuSeal image: builds it, starts it with a
# throwaway Postgres, creates a test user and API key, and checks the add-on.
# Everything it starts is removed at the end. Nothing leaves this machine
# except the image pulls from Docker Hub.
#
# Usage: ops/docuseal/test.sh [DOCUSEAL_VERSION] [extra.pdf ...]
#   Extra PDFs (for example a real contract package) are sent as one template.
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
VERSION="${1:-$(sed -n 's/^ARG DOCUSEAL_VERSION=//p' "$HERE/Dockerfile")}"
shift || true
EXTRA_PDFS=("$@")

RUN="ethyx-ds-test-$$"
NET="$RUN-net"
IMAGE="ethyx/docuseal:test-$VERSION"
PORT="${DOCUSEAL_TEST_PORT:-3999}"
URL="http://127.0.0.1:$PORT"
TMP="$(mktemp -d)"

cleanup() {
  docker rm -f "$RUN-app" "$RUN-db" >/dev/null 2>&1 || true
  docker network rm "$NET" >/dev/null 2>&1 || true
  rm -rf "$TMP"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; docker logs --tail 60 "$RUN-app" >&2 || true; exit 1; }
pass() { echo "ok   $*"; }

echo "Building $IMAGE"
docker build -q --build-arg "DOCUSEAL_VERSION=$VERSION" -t "$IMAGE" "$HERE" >/dev/null

docker network create "$NET" >/dev/null
docker run -d --name "$RUN-db" --network "$NET" \
  -e POSTGRES_USER=docuseal -e POSTGRES_PASSWORD=test -e POSTGRES_DB=docuseal \
  postgres:18-alpine >/dev/null
for _ in $(seq 60); do
  docker exec "$RUN-db" pg_isready -U docuseal -d docuseal >/dev/null 2>&1 && break
  sleep 1
done

docker run -d --name "$RUN-app" --network "$NET" -p "127.0.0.1:$PORT:3000" \
  -e DATABASE_URL="postgresql://docuseal:test@$RUN-db:5432/docuseal" \
  -e SECRET_KEY_BASE="$(openssl rand -hex 64)" \
  -e HOST="127.0.0.1:$PORT" \
  "$IMAGE" >/dev/null

echo "Waiting for DocuSeal"
for _ in $(seq 120); do
  curl -fsS "$URL/up" >/dev/null 2>&1 && break
  sleep 2
done
curl -fsS "$URL/up" >/dev/null || fail "DocuSeal did not start"
pass "DocuSeal $VERSION is up"

# Test account and API key, created directly (the setup page needs a browser).
TOKEN="$(docker exec "$RUN-app" sh -c 'cd /app && bundle exec rails runner "
  account = Account.create!(name: %q(ETHYX test), locale: %q(en-US), timezone: %q(UTC))
  user = account.users.create!(first_name: %q(Test), last_name: %q(User),
                               email: %q(test@example.invalid), password: SecureRandom.hex(16), role: %q(admin))
  print user.access_token.token
"' 2>/dev/null | tail -1)"
[ -n "$TOKEN" ] || fail "could not create the test user"
pass "test user and API key created"

api() { # METHOD PATH [JSON-FILE]
  local args=(-sS -o "$TMP/body" -w '%{http_code}' -X "$1" -H "X-Auth-Token: $TOKEN" "$URL$2")
  [ $# -ge 3 ] && args+=(-H 'Content-Type: application/json' --data-binary "@$3")
  curl "${args[@]}"
}

make_body() { # OUT NAME PDF...
  local out="$1" name="$2"; shift 2
  python3 - "$out" "$name" "$@" <<'PY'
import base64, json, os, sys
out, name, pdfs = sys.argv[1], sys.argv[2], sys.argv[3:]
docs = [{"name": os.path.basename(p), "file": base64.b64encode(open(p, "rb").read()).decode()} for p in pdfs]
json.dump({"name": name, "external_id": "ethyx-test-1", "documents": docs}, open(out, "w"))
PY
}

# 1. No key: refused.
code="$(curl -sS -o /dev/null -w '%{http_code}' -X POST "$URL/api/ethyx/templates/pdf")"
[ "$code" = 401 ] || fail "without a key expected 401, got $code"
pass "no API key: 401"

# 2. A PDF with a form field: template created, field picked up.
python3 "$HERE/make_test_pdf.py" "$TMP/test.pdf"
make_body "$TMP/req.json" "ETHYX add-on test" "$TMP/test.pdf"
code="$(api POST /api/ethyx/templates/pdf "$TMP/req.json")"
[ "$code" = 200 ] || fail "create expected 200, got $code: $(head -c 400 "$TMP/body")"
python3 - "$TMP/body" <<'PY' || fail "unexpected template JSON: $(head -c 600 "$TMP/body")"
import json, sys
t = json.load(open(sys.argv[1]))
assert t["name"] == "ETHYX add-on test", t["name"]
assert t["external_id"] == "ethyx-test-1", t["external_id"]
assert t["source"] == "api", t["source"]
assert len(t["documents"]) == 1, t["documents"]
assert len(t["schema"]) == 1 and t["schema"][0]["name"] == "test", t["schema"]
assert any(f.get("name") == "ethyx-test-field" for f in t["fields"]), t["fields"]
open(sys.argv[1] + ".id", "w").write(str(t["id"]))
PY
TID="$(cat "$TMP/body.id")"
pass "template $TID created from PDF, form field picked up"

# 3. The template is a normal template for the rest of the API.
code="$(api GET "/api/templates/$TID")"
[ "$code" = 200 ] || fail "GET template expected 200, got $code"
pass "GET /api/templates/$TID works"

# 4. Bad input: clear 422s, nothing created.
echo '{"name":"x","documents":[{"name":"a.pdf","file":"bm90IGEgcGRm"}]}' > "$TMP/bad1.json"
code="$(api POST /api/ethyx/templates/pdf "$TMP/bad1.json")"
[ "$code" = 422 ] || fail "non-PDF expected 422, got $code"
echo '{"name":"x","documents":[{"name":"a.pdf","file":"!!!"}]}' > "$TMP/bad2.json"
code="$(api POST /api/ethyx/templates/pdf "$TMP/bad2.json")"
[ "$code" = 422 ] || fail "bad base64 expected 422, got $code"
echo '{"name":"x","documents":["a.pdf"]}' > "$TMP/bad5.json"
code="$(api POST /api/ethyx/templates/pdf "$TMP/bad5.json")"
[ "$code" = 422 ] || fail "a document that is not an object expected 422, got $code"
echo '{"name":"x","documents":[]}' > "$TMP/bad3.json"
code="$(api POST /api/ethyx/templates/pdf "$TMP/bad3.json")"
[ "$code" = 400 ] || fail "empty documents expected 400, got $code"
python3 - "$TMP/test.pdf" > "$TMP/bad4.json" <<'PY'
import base64, json, sys
print(json.dumps({"documents": [{"name": "a.pdf", "file": base64.b64encode(open(sys.argv[1], "rb").read()).decode()}]}))
PY
code="$(api POST /api/ethyx/templates/pdf "$TMP/bad4.json")"
[ "$code" = 400 ] || fail "missing name expected 400, got $code"
code="$(api GET "/api/templates?limit=100")"
count="$(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["data"]))' "$TMP/body")"
[ "$count" = 1 ] || fail "bad requests left templates behind ($count templates)"
pass "bad input refused, nothing left behind"

# 5. Delete works (the adapter tidies up finished templates).
code="$(api DELETE "/api/templates/$TID")"
[ "$code" = 200 ] || fail "DELETE expected 200, got $code"
pass "template deleted"

# 6. Optional: real PDFs, for example a contract package.
if [ ${#EXTRA_PDFS[@]} -gt 0 ]; then
  make_body "$TMP/real.json" "ETHYX real package test" "${EXTRA_PDFS[@]}"
  code="$(api POST /api/ethyx/templates/pdf "$TMP/real.json")"
  [ "$code" = 200 ] || fail "real PDFs expected 200, got $code: $(head -c 400 "$TMP/body")"
  python3 - "$TMP/body" <<'PY'
import json, sys
t = json.load(open(sys.argv[1]))
print("ok   real PDFs: template %s, %d documents, %d fields found in the PDFs" % (t["id"], len(t["documents"]), len(t["fields"])))
for d in t["schema"]:
    print("       -", d["name"])
PY
fi

echo "All checks passed for DocuSeal $VERSION with the ETHYX add-on."
