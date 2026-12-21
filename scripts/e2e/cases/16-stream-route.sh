#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 16 - the stream routes of apisix
#
# A stream route is the tcp counterpart of a route: the client connects to the
# port of the route and apisix forwards everything it receives to the upstream
# of the route.
#
# The upstream of the case is the echo server of the stack - it answers with
# whatever it gets, so the client can see that the traffic really went
# through apisix and came back.
#
# The client is a plain bash, the runner of the ci has no netcat to install.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="16-stream-route"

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

stream_route_id="e2e-stream-01"
stream_port=9100
echo_port="${E2E_ECHO_PORT:-19992}"

# the port of the route is the port the client connects to, the upstream is
# where the traffic is forwarded to
stream_route_json=$(jq -nc --argjson port "${stream_port}" --arg node "127.0.0.1:${echo_port}" \
    '{server_addr:"127.0.0.1", server_port:$port, upstream:{type:"roundrobin", nodes:{($node):1}}}')


# --- clean up what an earlier run left behind --------------------------------
fun_api_post_json "/api/streamRoute/del" "$(jq -nc --arg id "${stream_route_id}" '{id:[$id]}')"


# --- the stream route ---------------------------------------------------------
fun_api_post_json "/api/streamRoute/put" \
    "$(jq -nc --arg id "${stream_route_id}" --arg raw "${stream_route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating a stream route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating a stream route returns a successful result"

fun_apisix_get "/stream_routes/${stream_route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the stream route is known to the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.server_addr" "127.0.0.1" \
    "apisix stored the address of the stream route"
fun_assert_json "${E2E_HTTP_BODY}" ".value.server_port" "${stream_port}" \
    "apisix stored the port of the stream route"
fun_assert_json "${E2E_HTTP_BODY}" ".value.upstream.nodes[\"127.0.0.1:${echo_port}\"]" "1" \
    "apisix stored the upstream of the stream route"


# --- the app knows the stream route --------------------------------------------
fun_api_get "/api/streamRoute?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the stream routes answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${stream_route_id}" \
    "the new stream route is in the list"

fun_api_get "/api/streamRoute?id=${stream_route_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading a stream route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data[0].id" "${stream_route_id}" \
    "the stream route keeps its id"
fun_assert_json "${E2E_HTTP_BODY}" ".data[0].serverPort" "${stream_port}" \
    "the app shows the port of the stream route"


# --- the traffic goes through apisix -------------------------------------------
# apisix picks the stream route up from etcd a moment after it was written,
# so the connection is tried until the traffic comes back
reply=""
waited=0
while [ "${waited}" -lt 30 ]; do
    reply=$(timeout 3 bash -c \
        "exec 3<>/dev/tcp/127.0.0.1/${stream_port}; printf 'hello-e2e\n' >&3; head -n 1 <&3" 2>/dev/null || true)
    if [ -n "${reply}" ]; then
        break
    fi
    sleep 1
    waited=$((waited + 1))
done

fun_assert_contains "${reply}" "hello-e2e" \
    "the stream route forwards the traffic to the upstream and back"


# --- remove it again ------------------------------------------------------------
fun_api_post_json "/api/streamRoute/del" "$(jq -nc --arg id "${stream_route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the stream route answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the stream route returns a successful result"

fun_apisix_get "/stream_routes/${stream_route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the stream route is gone from the apisix admin api"


fun_assert_summary
