#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 18 - the endpoints every page of the app uses
#
# The pages of the app do not talk to apisix directly - they use a handful of
# endpoints of the app itself: the list of the plugins, the metadata of the
# plugins, a sample of every kind of resource, the yaml of a resource and the
# raw text of a resource.
#
# The case walks through them and looks at the pages themselves as well -
# they are html, and they send the visitor to the login when there is no
# token.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="18-admin-pages"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

# the case puts a route into apisix, so the instance has to point at the
# apisix of the stack
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack"
    fun_assert_summary
    exit 1
fi

route_id="e2e-route-raw"
route_json='{
  "name": "e2e-route-raw",
  "uri": "/e2e/raw/*",
  "priority": 10,
  "status": 1,
  "upstream": {
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
  }
}'


# --- clean up what an earlier run left behind --------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"


# --- the plugins of apisix ----------------------------------------------------
fun_api_get "/api/plugin"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the plugins answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the plugins returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "array" "the plugins are a list"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].name]" "key-auth" \
    "the list holds the key-auth plugin"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].name]" "limit-count" \
    "the list holds the limit-count plugin"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].name]" "proxy-rewrite" \
    "the list holds the proxy-rewrite plugin"


# --- the metadata of the plugins -----------------------------------------------
fun_api_get "/api/pluginMetadata"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the plugin metadata answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "object" \
    "the plugin metadata is a map of the plugins"
fun_assert_json "${E2E_HTTP_BODY}" ".data | has(\"key-auth\")" "true" \
    "the map holds the key-auth plugin"

fun_api_get "/api/pluginMetadata/has?id=key-auth"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "asking for the metadata of a plugin answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "boolean" \
    "the answer says whether the plugin has a metadata"


# --- the metadata of a plugin can be written ------------------------------------
fun_api_post_json "/api/pluginMetadata/put" \
    "$(jq -nc --arg id "limit-count" --arg raw \
        '{"limit_header":"X-RateLimit-Limit","remaining_header":"X-RateLimit-Remaining","reset_header":"X-RateLimit-Reset"}' \
        '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting the metadata of a plugin answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "putting the metadata returns a successful result"

fun_apisix_get "/plugin_metadata/limit-count"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the metadata is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.limit_header" "X-RateLimit-Limit" \
    "apisix stored the metadata of the plugin"

fun_api_get "/api/pluginMetadata/has?id=limit-count"
fun_assert_json "${E2E_HTTP_BODY}" ".data" "true" "the plugin has a metadata now"

fun_api_post_json "/api/pluginMetadata/del" "$(jq -nc --arg id "limit-count" '{id:$id}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the metadata of a plugin answers 200"

fun_apisix_get "/plugin_metadata/limit-count"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the metadata is gone from the apisix admin api"


# --- a sample of every kind of resource ------------------------------------------
# the sample is the text of a json document - the app has a sample of its own
# for the route and for the credential, the other classes answer with the
# text "null"
for cls in route upstream service consumer consumerGroup credential proto ssl secret streamRoute pluginConfig globalRule; do
    fun_api_get "/api/${cls}/sample"
    fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the sample of ${cls} answers 200"
    fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the sample of ${cls} returns a successful result"
    fun_assert_json "${E2E_HTTP_BODY}" ".data.rawData | fromjson | type | IN(\"object\",\"null\")" "true" \
        "the sample of ${cls} is json"
done

for cls in route credential ssl; do
    fun_api_get "/api/${cls}/sample"
    fun_assert_json "${E2E_HTTP_BODY}" ".data.rawData | fromjson | type" "object" \
        "the sample of ${cls} is a json object"
done


# --- the raw text of a resource ------------------------------------------------
# the yaml and the raw text of a resource need the resource itself, so the
# route is created first
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route returns a successful result"


# --- the yaml of a resource -------------------------------------------------------
# the endpoint answers for the resources that are named - without a name it
# has nothing to look for
fun_api_get "/api/route/yaml?id=${route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the yaml of the routes answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the yaml of the routes returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "array" "the yaml of the routes is a list"
fun_assert_json "${E2E_HTTP_BODY}" ".data[0].uri" "/e2e/raw/*" \
    "the yaml holds the route that was named"


# --- the raw text of the resource ------------------------------------------------
fun_api_get "/api/raw?cls=route&id=${route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the raw text of a route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "${route_id}" "the raw text knows the route"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".data.rawData" "/e2e/raw/*" \
    "the raw text holds the route"

fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the route answers 200"


# --- the pages of the app -------------------------------------------------------
# the index of the app lives at /admin, without a slash behind it
for page in "" route user ssl manifest consumer inst; do
    if [ -z "${page}" ]; then
        path="/admin"
    else
        path="/admin/${page}"
    fi
    fun_api_get "${path}"
    fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the page ${path} answers 200"
    fun_assert_contains "${E2E_HTTP_BODY}" "<html" "the page ${path} is html"
done


# --- the pages need a token -----------------------------------------------------
fun_api_get_anon "/admin/route"
fun_assert_eq "302" "${E2E_HTTP_STATUS}" "the page sends a visitor without a token to the login"

fun_api_get_anon "/api/route?page=1&limit=10"
fun_assert_eq "401" "${E2E_HTTP_STATUS}" "the api refuses a request without a token"


fun_assert_summary
