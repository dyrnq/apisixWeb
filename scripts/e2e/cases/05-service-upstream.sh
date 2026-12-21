#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 05 - upstream, service and a route bound to a service
#
# Same chain as the other cases, but the route points at a service instead of
# carrying its own upstream - which is how a real deployment shares one
# upstream between several routes.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="05-service-upstream"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

upstream_id="e2e-upstream"
service_id="e2e-service"
route_id="e2e-route-service"

upstream_json='{
  "name": "e2e-upstream",
  "type": "roundrobin",
  "pass_host": "pass",
  "scheme": "http",
  "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
}'

service_json='{
  "name": "e2e-service",
  "upstream_id": "e2e-upstream",
  "desc": "e2e service"
}'

route_json='{
  "name": "e2e-route-service",
  "uri": "/e2e/service/*",
  "priority": 10,
  "status": 1,
  "service_id": "e2e-service",
  "plugins": {
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/service/?(.*)", "/$1" ]
    }
  }
}'


# --- upstream ---------------------------------------------------------------
fun_api_post_json "/api/upstream/put" \
    "$(jq -nc --arg id "${upstream_id}" --arg raw "${upstream_json}" '{id:$id, rawData:$raw}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the upstream returns a successful result"

fun_apisix_get "/upstreams/${upstream_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the upstream is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.nodes[0].host" "127.0.0.1" \
    "apisix stored the host of the upstream node"
fun_assert_json "${E2E_HTTP_BODY}" ".value.nodes[0].port" "9991" \
    "apisix stored the port of the upstream node"


# --- service ----------------------------------------------------------------
fun_api_post_json "/api/service/put" \
    "$(jq -nc --arg id "${service_id}" --arg raw "${service_json}" '{id:$id, rawData:$raw}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the service returns a successful result"

fun_apisix_get "/services/${service_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the service is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.upstream_id" "${upstream_id}" \
    "apisix bound the service to the upstream"


# --- route bound to the service ---------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route returns a successful result"

fun_apisix_get "/routes/${route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the route is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.service_id" "${service_id}" \
    "apisix bound the route to the service"


# --- and the traffic flows through it ---------------------------------------
fun_wait_status "${APISIX_PROXY_URL}/e2e/service/get" "200" 30

fun_proxy_get "/e2e/service/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the proxy serves the route bound to the service"
fun_assert_json "${E2E_HTTP_BODY}" ".url | endswith(\"/get\")" "true" \
    "the upstream received the rewritten path"


# --- clean up ---------------------------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_api_post_json "/api/service/del" "$(jq -nc --arg id "${service_id}" '{id:[$id]}')"
fun_api_post_json "/api/upstream/del" "$(jq -nc --arg id "${upstream_id}" '{id:[$id]}')"

fun_apisix_get "/routes/${route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route is gone"
fun_apisix_get "/services/${service_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the service is gone"
fun_apisix_get "/upstreams/${upstream_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the upstream is gone"


fun_assert_summary
