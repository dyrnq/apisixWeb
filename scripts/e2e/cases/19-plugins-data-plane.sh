#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 19 - the plugins of apisix on the data plane
#
# The other cases show that the app writes the plugins of a route into apisix.
# This one shows that they really do something: every plugin gets a route of
# its own and the answer of the proxy has to change because of it.
#
# Every route is written, looked at and removed again, so the case needs
# nothing from the cases before it.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="19-plugins-data-plane"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

# the case puts routes into apisix, so the instance has to point at the
# apisix of the stack
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack"
    fun_assert_summary
    exit 1
fi

# the upstream of every route - the echo of the go-httpbin
upstream_json='{
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
}'

# fun_put_route <id> <uri> <plugins-json> - write a route with its plugins
fun_put_route() {
    local id="$1" uri="$2" plugins="$3"
    local route_json
    route_json=$(jq -nc --arg name "${id}" --arg uri "${uri}" \
        --arg upstream "${upstream_json}" --argjson plugins "${plugins}" \
        '{name:$name, uri:$uri, priority:10, status:1, plugins:$plugins, upstream:($upstream|fromjson)}')

    fun_api_post_json "/api/route/put" \
        "$(jq -nc --arg id "${id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"
}

# fun_del_route <id> - remove a route again
fun_del_route() {
    fun_api_post_json "/api/route/del" "$(jq -nc --arg id "$1" '{id:[$id]}')"
}


# --- the redirect plugin --------------------------------------------------------
# the plugin sends the visitor somewhere else, the upstream is never asked
fun_put_route "e2e-plug-redirect" "/e2e/redirect/*" \
    '{"redirect":{"uri":"/e2e/target","ret_code":302}}'

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the redirect answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the redirect returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/redirect/get" "302" 30

fun_proxy_get "/e2e/redirect/get"
fun_assert_eq "302" "${E2E_HTTP_STATUS}" "the redirect plugin sends the visitor away"
fun_assert_head_contains "location: /e2e/target" \
    "the redirect plugin names the place it sends the visitor to"

fun_del_route "e2e-plug-redirect"


# --- the response rewrite plugin ------------------------------------------------
# the plugin writes its own body and its own header over the answer of the
# upstream
fun_put_route "e2e-plug-rewrite" "/e2e/rewrite/*" \
    '{"proxy-rewrite":{"regex_uri":["^/e2e/rewrite/?(.*)","/$1"]},"response-rewrite":{"body":"e2e-rewritten","headers":{"X-E2E-Rewritten":"yes"}}}'

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the response rewrite answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the response rewrite returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/rewrite/get" "200" 30

fun_proxy_get "/e2e/rewrite/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the route of the response rewrite answers 200"
fun_assert_eq "e2e-rewritten" "$(fun_trim_end "${E2E_HTTP_BODY}")" \
    "the response rewrite plugin writes its own body"
fun_assert_head_contains "x-e2e-rewritten: yes" \
    "the response rewrite plugin adds its own header"

fun_del_route "e2e-plug-rewrite"


# --- the cors plugin -----------------------------------------------------------
# the plugin tells the browser which origin is allowed to read the answer
fun_put_route "e2e-plug-cors" "/e2e/cors/*" \
    '{"proxy-rewrite":{"regex_uri":["^/e2e/cors/?(.*)","/$1"]},"cors":{"allow_origins":"http://e2e.example.com"}}'

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the cors answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the cors returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/cors/get" "200" 30

fun_proxy_get_with_header "Origin" "http://e2e.example.com" "/e2e/cors/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the route of the cors answers 200"
fun_assert_head_contains "access-control-allow-origin: http://e2e.example.com" \
    "the cors plugin allows the origin that asked"

fun_del_route "e2e-plug-cors"


# --- the ip restriction plugin -------------------------------------------------
# the request of the case comes from 127.0.0.1, the list of the plugin does not
# hold it
fun_put_route "e2e-plug-ip" "/e2e/ip/*" \
    '{"ip-restriction":{"whitelist":["10.0.0.1"]}}'

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the ip restriction answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the ip restriction returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/ip/get" "403" 30

fun_proxy_get "/e2e/ip/get"
fun_assert_eq "403" "${E2E_HTTP_STATUS}" "the ip restriction plugin turns the request away"

fun_del_route "e2e-plug-ip"


# --- the ua restriction plugin -------------------------------------------------
# the plugin holds the user agents that are allowed
fun_put_route "e2e-plug-ua" "/e2e/ua/*" \
    '{"proxy-rewrite":{"regex_uri":["^/e2e/ua/?(.*)","/$1"]},"ua-restriction":{"allowlist":["e2e-agent"]}}'

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the ua restriction answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the ua restriction returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/ua/get" "403" 30

fun_proxy_get_with_header "User-Agent" "other-agent" "/e2e/ua/get"
fun_assert_eq "403" "${E2E_HTTP_STATUS}" "the ua restriction plugin turns another agent away"

fun_proxy_get_with_header "User-Agent" "e2e-agent" "/e2e/ua/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the ua restriction plugin lets the allowed agent through"

fun_del_route "e2e-plug-ua"


# --- the basic auth plugin -----------------------------------------------------
# the credentials of the plugin live in the consumer, the route only says that
# it wants them
credential_json='{
  "username": "e2e-plug-consumer",
  "desc": "the consumer of the basic auth",
  "plugins": {
    "basic-auth": {
      "username": "e2e-user",
      "password": "e2e-pass"
    }
  }
}'

fun_api_post_json "/api/consumer/put" \
    "$(jq -nc --arg id "e2e-plug-consumer" --arg raw "${credential_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the consumer of the basic auth answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the consumer of the basic auth returns a successful result"

fun_put_route "e2e-plug-basic" "/e2e/basic/*" \
    '{"proxy-rewrite":{"regex_uri":["^/e2e/basic/?(.*)","/$1"]},"basic-auth":{}}'

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the basic auth answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the basic auth returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/basic/get" "401" 30

fun_proxy_get "/e2e/basic/get"
fun_assert_eq "401" "${E2E_HTTP_STATUS}" "the basic auth plugin turns a visitor without a credential away"

# the credential of the basic auth is the name and the password behind it
basic=$(printf '%s' "e2e-user:e2e-pass" | base64 | tr -d '\n')

fun_proxy_get_with_header "Authorization" "Basic ${basic}" "/e2e/basic/get"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the basic auth plugin lets the right credential through"

fun_del_route "e2e-plug-basic"

fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "e2e-plug-consumer" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the consumer of the basic auth answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the consumer of the basic auth returns a successful result"


# --- the uri blocker plugin ----------------------------------------------------
# the plugin turns the paths that match its list away
fun_put_route "e2e-plug-blocker" "/e2e/blocked/*" \
    '{"uri-blocker":{"block_rules":["^/e2e/blocked/.*"]}}'

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the uri blocker answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the uri blocker returns a successful result"

fun_wait_status "${APISIX_PROXY_URL}/e2e/blocked/get" "403" 30

fun_proxy_get "/e2e/blocked/get"
fun_assert_eq "403" "${E2E_HTTP_STATUS}" "the uri blocker plugin turns the blocked path away"

fun_del_route "e2e-plug-blocker"


# --- nothing is left behind ----------------------------------------------------
for id in e2e-plug-redirect e2e-plug-rewrite e2e-plug-cors e2e-plug-ip e2e-plug-ua e2e-plug-basic e2e-plug-blocker; do
    fun_apisix_get "/routes/${id}"
    fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route ${id} is gone from the apisix admin api"
done


fun_assert_summary
