#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 13 - the consumers and the key-auth plugin
#
# A consumer is a client of apisix. The key-auth plugin gives it a key and
# every route that uses the plugin asks for it - a request without the key is
# rejected before it ever reaches an upstream.
#
# The case writes a consumer, puts a route in front of the upstream that
# asks for the key and checks that the proxy really rejects the request
# without it and really serves it with it.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="13-consumer"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

# the case puts resources into apisix, so the instance has to point at the
# apisix of the stack
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack"
    fun_assert_summary
    exit 1
fi

consumer_id="e2e-consumer-01"
consumer_key="e2e-key-0123456789"
route_id="e2e-route-consumer"

consumer_json='{
  "username": "e2e-consumer-01",
  "desc": "e2e consumer",
  "plugins": {
    "key-auth": {
      "key": "e2e-key-0123456789"
    }
  }
}'

route_json='{
  "name": "e2e-route-consumer",
  "uri": "/e2e/consumer/*",
  "priority": 10,
  "status": 1,
  "plugins": {
    "key-auth": {},
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/consumer/?(.*)", "/$1" ]
    }
  },
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
  }
}'


# --- clean up what an earlier run left behind --------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "${consumer_id}" '{id:[$id]}')"


# --- the consumer ------------------------------------------------------------
fun_api_post_json "/api/consumer/put" \
    "$(jq -nc --arg id "${consumer_id}" --arg raw "${consumer_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a consumer answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting a consumer returns a successful result"

fun_apisix_get "/consumers/${consumer_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the consumer is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.username" "${consumer_id}" \
    "apisix stored the name of the consumer"
fun_assert_json "${E2E_HTTP_BODY}" ".value.plugins[\"key-auth\"].key" "${consumer_key}" \
    "apisix stored the key of the consumer"

fun_api_get "/api/consumer?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the consumers answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the consumers returns a successful result"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].username]" "${consumer_id}" \
    "the new consumer is in the list"


# --- the route that asks for the key -----------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating a route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating a route returns a successful result"


# --- the proxy asks for the key ----------------------------------------------
fun_wait_status "${APISIX_PROXY_URL}/e2e/consumer/get" "401" 30

fun_proxy_get "/e2e/consumer/get"
fun_assert_eq "401" "${E2E_HTTP_STATUS}" "the proxy rejects a request without the key"


# --- the proxy serves the request with the key -------------------------------
fun_proxy_get_with_header "apikey" "${consumer_key}" "/e2e/consumer/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the proxy serves a request with the key"
fun_assert_json "${E2E_HTTP_BODY}" ".url | endswith(\"/get\")" "true" \
    "the upstream received the rewritten path"


# --- a wrong key is rejected as well ----------------------------------------
fun_proxy_get_with_header "apikey" "e2e-wrong-key" "/e2e/consumer/get"
fun_assert_eq "401" "${E2E_HTTP_STATUS}" "the proxy rejects a request with a wrong key"


# --- remove it again ---------------------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the route answers 200"

fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "${consumer_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the consumer answers 200"

fun_apisix_get "/consumers/${consumer_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the consumer is gone from the apisix admin api"


fun_assert_summary
