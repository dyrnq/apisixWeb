#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 07 - object storage behind the proxy
#
# The same shape as scripts/test-minio.sh, but driven through the apisixWeb
# api instead of the apisix admin api, and against silo - the community
# successor of minio - instead of the abandoned minio images.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="07-silo"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

route_id="e2e-route-silo"
route_json='{
  "name": "e2e-route-silo",
  "uri": "/e2e/silo/*",
  "priority": 10,
  "status": 1,
  "plugins": {
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/silo/?(.*)", "/test/$1" ]
    }
  },
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 19000, "weight": 1 } ]
  }
}'


# --- the object store itself ------------------------------------------------
status=$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 \
    "http://127.0.0.1:19000/test/hello.txt" || true)
fun_assert_eq "200" "${status}" "the object is readable straight from silo"

body=$(curl -s --max-time 15 "http://127.0.0.1:19000/test/hello.txt" || true)
fun_assert_contains "${body}" "localhost" "the object holds the content of /etc/hosts"


# --- and through the proxy --------------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/silo/hello.txt" "200" 30

fun_proxy_get "/e2e/silo/hello.txt"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the proxy serves the object of the bucket"
fun_assert_contains "${E2E_HTTP_BODY}" "localhost" "the object survived the way through the proxy"


# --- clean up ---------------------------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "deleting the route returns a successful result"


fun_assert_summary
