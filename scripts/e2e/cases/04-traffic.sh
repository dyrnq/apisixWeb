#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 04 - real traffic through the proxy
#
# The whole point of apisixWeb is that it manages the traffic of apisix. This
# case creates a route through the api, calls the proxy port and checks that
# the request really reached the upstream - and that disabling, enabling and
# deleting the route changes what the proxy answers.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="04-traffic"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

route_id="e2e-route-traffic"
route_json='{
  "name": "e2e-route-traffic",
  "uri": "/e2e/traffic/*",
  "priority": 10,
  "status": 1,
  "plugins": {
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/traffic/?(.*)", "/$1" ]
    }
  },
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
  }
}'


# --- create the route -------------------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route returns a successful result"


# --- the proxy serves it ----------------------------------------------------
fun_wait_status "${APISIX_PROXY_URL}/e2e/traffic/get" "200" 30

fun_proxy_get "/e2e/traffic/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the proxy forwards the request to the upstream"
fun_assert_json "${E2E_HTTP_BODY}" ".url | endswith(\"/get\")" "true" \
    "the upstream received the rewritten path"
fun_assert_json "${E2E_HTTP_BODY}" ".headers | type" "object" \
    "the upstream received the request headers"

# the status code of the upstream is passed through untouched
fun_proxy_get "/e2e/traffic/status/418"
fun_assert_eq "418" "${E2E_HTTP_STATUS}" "the status code of the upstream is passed through"


# --- a disabled route stops serving ----------------------------------------
fun_api_post_json "/api/route/disable" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "disabling the route returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/traffic/get" "404" 30
fun_proxy_get "/e2e/traffic/get"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "a disabled route is not served any more"


# --- enabling it brings the traffic back ------------------------------------
fun_api_post_json "/api/route/enable" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "enabling the route returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/traffic/get" "200" 30
fun_proxy_get "/e2e/traffic/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "an enabled route is served again"


# --- deleting it removes the route ------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "deleting the route returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/traffic/get" "404" 30
fun_proxy_get "/e2e/traffic/get"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "a deleted route is not served any more"


fun_assert_summary
