#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 03 - route crud
#
# Writes a route through apisixWeb and checks that the change really landed in
# apisix: the admin api has to show the route, the listing has to find it, the
# raw editor has to read it back, enable/disable has to flip the status and
# delete has to remove it.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="03-route-crud"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

route_id="e2e-route-crud"
route_json='{
  "name": "e2e-route-crud",
  "uri": "/e2e/crud",
  "priority": 10,
  "status": 1,
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
  }
}'


# --- create -----------------------------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating a route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating a route returns a successful result"


# --- apisix really has it ---------------------------------------------------
fun_apisix_get "/routes/${route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the route is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.uri" "/e2e/crud" "apisix stored the uri of the route"
fun_assert_json "${E2E_HTTP_BODY}" ".value.name" "e2e-route-crud" "apisix stored the name of the route"
fun_assert_json "${E2E_HTTP_BODY}" ".value.upstream.nodes[0].port" "9991" \
    "apisix stored the upstream node of the route"


# --- apisixweb can list it --------------------------------------------------
fun_api_get "/api/route?page=1&limit=10&id=${route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the route returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".total" "1" "listing by id returns exactly one route"
fun_assert_json "${E2E_HTTP_BODY}" ".data[0].id" "${route_id}" "the listed route is the one we created"


# --- the raw editor reads it back ------------------------------------------
fun_api_post_json "/api/raw" "$(jq -nc --arg id "${route_id}" '{id:$id, cls:"route"}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading the raw route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "reading the raw route returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data.rawData | fromjson | .uri" "/e2e/crud" \
    "the raw editor returns the same uri"
fun_assert_json "${E2E_HTTP_BODY}" ".data.rawData | fromjson | .upstream.nodes[0].host" "127.0.0.1" \
    "the raw editor returns the same upstream"


# --- disable / enable -------------------------------------------------------
fun_api_post_json "/api/route/disable" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "disabling the route returns a successful result"

fun_apisix_get "/routes/${route_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".value.status" "0" "apisix stored the disabled status"

fun_api_post_json "/api/route/enable" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "enabling the route returns a successful result"

fun_apisix_get "/routes/${route_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".value.status" "1" "apisix stored the enabled status again"


# --- delete -----------------------------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "deleting the route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "deleting the route returns a successful result"

fun_apisix_get "/routes/${route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route is gone from the apisix admin api"


fun_assert_summary
