#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 14 - the plugin configs and the global rules
#
# A plugin config is a set of plugins that a route can point at instead of
# carrying them itself. A global rule is a set of plugins that every route
# gets, no matter what it says.
#
# Both are only worth something when they change what the proxy does, so the
# case watches the traffic: the plugin config has to rewrite the path of a
# request and the global rule has to reject the second request.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="14-plugin-config-global-rule"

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

plugin_config_id="e2e-plugin-config-01"
global_rule_id="e2e-global-rule-01"
plugin_config_route_id="e2e-route-plugin-config"
limit_count_route_id="e2e-route-limit-count"

plugin_config_json='{
  "desc": "e2e plugin config",
  "plugins": {
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/plugin-config/?(.*)", "/$1" ]
    }
  }
}'

global_rule_json='{
  "plugins": {
    "limit-count": {
      "count": 1,
      "time_window": 60,
      "rejected_code": 503
    }
  }
}'

# the route points at the plugin config, it carries no plugins of its own -
# a plugin of the route would win over the one of the plugin config
plugin_config_route_json='{
  "name": "e2e-route-plugin-config",
  "uri": "/e2e/plugin-config/*",
  "priority": 10,
  "status": 1,
  "plugin_config_id": "e2e-plugin-config-01",
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
  }
}'

# the route rewrites the path as well, the upstream only knows "/get" - a
# request that reaches it with the whole path would answer 404 and the wait
# for the route would never see the 200 it is waiting for
limit_count_route_json='{
  "name": "e2e-route-limit-count",
  "uri": "/e2e/limit-count/*",
  "priority": 10,
  "status": 1,
  "plugins": {
    "proxy-rewrite": {
      "regex_uri": [ "^/e2e/limit-count/?(.*)", "/$1" ]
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
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${plugin_config_route_id}" '{id:[$id]}')"
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${limit_count_route_id}" '{id:[$id]}')"
fun_api_post_json "/api/pluginConfig/del" "$(jq -nc --arg id "${plugin_config_id}" '{id:[$id]}')"
fun_api_post_json "/api/globalRule/del" "$(jq -nc --arg id "${global_rule_id}" '{id:[$id]}')"


# --- the plugin config -------------------------------------------------------
fun_api_post_json "/api/pluginConfig/put" \
    "$(jq -nc --arg id "${plugin_config_id}" --arg raw "${plugin_config_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a plugin config answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting a plugin config returns a successful result"

fun_apisix_get "/plugin_configs/${plugin_config_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the plugin config is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.plugins[\"proxy-rewrite\"].regex_uri[0]" \
    "^/e2e/plugin-config/?(.*)" "apisix stored the rewrite of the plugin config"

fun_api_get "/api/pluginConfig?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the plugin configs answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${plugin_config_id}" \
    "the new plugin config is in the list"


# --- a route that uses it ----------------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${plugin_config_route_id}" --arg raw "${plugin_config_route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the plugin config answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route returns a successful result"

fun_apisix_get "/routes/${plugin_config_route_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".value.plugin_config_id" "${plugin_config_id}" \
    "apisix stored the plugin config of the route"


# --- the plugin config really rewrites the path ------------------------------
fun_wait_status "${APISIX_PROXY_URL}/e2e/plugin-config/get" "200" 30

fun_proxy_get "/e2e/plugin-config/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the proxy serves the request"
fun_assert_json "${E2E_HTTP_BODY}" ".url | endswith(\"/get\")" "true" \
    "the plugin config of the route rewrote the path"


# --- the global rule ---------------------------------------------------------
# the global rule counts every request of every route, so it is created
# after the plugin config has done its work
fun_api_post_json "/api/globalRule/put" \
    "$(jq -nc --arg id "${global_rule_id}" --arg raw "${global_rule_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a global rule answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting a global rule returns a successful result"

fun_apisix_get "/global_rules/${global_rule_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the global rule is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.plugins[\"limit-count\"].count" "1" \
    "apisix stored the limit of the global rule"

fun_api_get "/api/globalRule?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the global rules answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${global_rule_id}" \
    "the new global rule is in the list"


# --- the global rule limits the traffic --------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${limit_count_route_id}" --arg raw "${limit_count_route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the global rule answers 200"

# the wait asks until the route answers - that request is the one the limit
# lets through, a request to a route that is not there yet is not counted
fun_wait_status "${APISIX_PROXY_URL}/e2e/limit-count/get" "200" 30

fun_proxy_get "/e2e/limit-count/get"
fun_assert_eq "503" "${E2E_HTTP_STATUS}" "the second request is rejected by the global rule"


# --- remove it again ---------------------------------------------------------
# the plugin config cannot go while a route still points at it
fun_api_post_json "/api/pluginConfig/del" "$(jq -nc --arg id "${plugin_config_id}" '{id:[$id]}')"
fun_assert_ne "200" "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.code' 2>/dev/null || echo "")" \
    "the plugin config cannot be removed while the route points at it"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".description" "still using it" \
    "the answer says that the plugin config is still in use"

fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${plugin_config_route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the route of the plugin config answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the route of the plugin config works"

fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${limit_count_route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the route of the global rule answers 200"

fun_api_post_json "/api/pluginConfig/del" "$(jq -nc --arg id "${plugin_config_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the plugin config answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the plugin config works"

fun_api_post_json "/api/globalRule/del" "$(jq -nc --arg id "${global_rule_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the global rule answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the global rule works"

fun_apisix_get "/global_rules/${global_rule_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the global rule is gone from the apisix admin api"

fun_apisix_get "/plugin_configs/${plugin_config_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the plugin config is gone from the apisix admin api"

fun_apisix_get "/routes/${plugin_config_route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route of the plugin config is gone from the apisix admin api"


fun_assert_summary
