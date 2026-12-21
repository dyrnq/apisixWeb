#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 06 - export and import
#
# The export downloads a tar.gz holding every resource of the apisix instance.
# The import pushes such an archive back into apisix. The round trip is checked
# by deleting a route in between and looking at it again afterwards.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="06-export-import"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

route_id="e2e-route-export"
route_json='{
  "name": "e2e-route-export",
  "uri": "/e2e/export",
  "priority": 10,
  "status": 1,
  "plugins": {
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/export", "/get" ]
    }
  },
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
  }
}'

mkdir -p "${E2E_TMP_DIR}"
export_file="${E2E_TMP_DIR}/export-${route_id}.tar.gz"
import_body="${E2E_TMP_DIR}/import-${route_id}.json"


# --- a route to export ------------------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route returns a successful result"


# --- export -----------------------------------------------------------------
status=$(curl -s -o "${export_file}" -w '%{http_code}' --max-time 60 \
    -H "Cookie: TOKEN=${E2E_TOKEN}; INSTID=${E2E_INSTID}" \
    "${APISIXWEB_URL}/api/tar/export?id=${E2E_INSTID}&format=json" || true)
fun_assert_eq "200" "${status}" "the export answers 200"

if [ -s "${export_file}" ]; then
    fun_assert_ok "the export produced a file"
else
    fun_assert_fail "the export produced a file"
fi

if gzip -t "${export_file}" >/dev/null 2>&1; then
    fun_assert_ok "the export is a valid gzip archive"
else
    fun_assert_fail "the export is a valid gzip archive"
fi

listing=$(tar -tzf "${export_file}" 2>/dev/null || true)
fun_assert_contains "${listing}" "route/${route_id}.json" "the archive holds the exported route"


# --- remove the route, so the import has something to bring back ------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "deleting the route returns a successful result"

fun_apisix_get "/routes/${route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route is gone before the import"


# --- import -----------------------------------------------------------------
status=$(curl -s -o "${import_body}" -w '%{http_code}' --max-time 60 \
    -X POST \
    -H "Cookie: TOKEN=${E2E_TOKEN}; INSTID=${E2E_INSTID}" \
    -F "file=@${export_file}" \
    -F "id=${E2E_INSTID}" \
    "${APISIXWEB_URL}/api/tar/import" || true)

fun_assert_eq "200" "${status}" "the import answers 200"
fun_assert_json "$(cat "${import_body}")" ".code" "200" "the import returns a successful result"


# --- the route came back ----------------------------------------------------
fun_apisix_get "/routes/${route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the imported route is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.uri" "/e2e/export" "the imported route kept its uri"
fun_assert_json "${E2E_HTTP_BODY}" ".value.upstream.nodes[0].port" "9991" \
    "the imported route kept its upstream"


# --- and it serves again ----------------------------------------------------
fun_wait_status "${APISIX_PROXY_URL}/e2e/export" "200" 30
fun_proxy_get "/e2e/export"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the imported route is served by the proxy"


# --- clean up ---------------------------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"


fun_assert_summary
