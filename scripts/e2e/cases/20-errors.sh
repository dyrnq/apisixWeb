#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 20 - the errors of the app
#
# The app answers with the http status 200 even when it could not do what it was
# asked - the code in the body tells that something went wrong. That is only
# useful when the code really says so, so the case hands the app things it can
# not do and looks at the answer:
#
# - a route whose text is not json at all
# - a route that apisix refuses because it misses a part of the schema
# - a service that a route still uses - apisix does not let it go
# - a route that is not there any more
# - an apisix instance that is not there at all
# - a kind of resource the app does not know
#
# A ui that says "ok" when apisix said no is worse than no ui at all.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="20-errors"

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

broken_route_id="e2e-route-broken"
missing_uri_route_id="e2e-route-no-uri"
service_id="e2e-service-in-use"
route_id="e2e-route-in-use"

upstream_json='{
    "type": "roundrobin",
    "pass_host": "pass",
    "scheme": "http",
    "nodes": [ { "host": "127.0.0.1", "port": 9991, "weight": 1 } ]
}'

service_json=$(jq -nc --arg id "${service_id}" --arg upstream "${upstream_json}" \
    '{id:$id, name:$id, upstream:($upstream|fromjson)}')

route_json=$(jq -nc --arg id "${route_id}" --arg service "${service_id}" \
    '{name:$id, uri:"/e2e/in-use/*", priority:10, status:1, service_id:$service}')


# --- a route whose text is not json --------------------------------------------
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${broken_route_id}" --arg raw "this is not json" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a route that is not json answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "400" "the route that is not json is refused"
fun_assert_json "${E2E_HTTP_BODY}" ".description | length > 0" "true" \
    "the answer says what went wrong"

fun_apisix_get "/routes/${broken_route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route that is not json never reached apisix"


# --- a route that apisix refuses ------------------------------------------------
# the text is json, but the route misses its uri - apisix does not take a
# route like that
fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${missing_uri_route_id}" --arg upstream "${upstream_json}" \
        '{id:$id, rawData:({name:$id, status:1, upstream:($upstream|fromjson)}|tojson)}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting a route without a uri answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "400" "the route without a uri is refused"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".description" "invalid configuration" \
    "the answer carries the words of apisix about the route"

fun_apisix_get "/routes/${missing_uri_route_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the route without a uri never reached apisix"


# --- a service that a route still uses ------------------------------------------
fun_api_post_json "/api/service/put" \
    "$(jq -nc --arg id "${service_id}" --arg raw "${service_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the service answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the service returns a successful result"

fun_api_post_json "/api/route/put" \
    "$(jq -nc --arg id "${route_id}" --arg raw "${route_json}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "creating the route of the service answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "creating the route of the service returns a successful result"

# apisix keeps a service that a route still uses
fun_api_post_json "/api/service/del" "$(jq -nc --arg id "${service_id}" '{id:[$id]}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the service that is in use answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "400" "the service that is in use is not removed"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".description" "still using" \
    "the answer says that the service is still in use"

fun_apisix_get "/services/${service_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the service is still there"

# the route goes first, then the service
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "${route_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the route of the service answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the route of the service returns a successful result"

fun_api_post_json "/api/service/del" "$(jq -nc --arg id "${service_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the service answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the service returns a successful result"


# --- a route that is not there ---------------------------------------------------
fun_api_post_json "/api/route/del" "$(jq -nc --arg id "e2e-route-never-was" '{id:[$id]}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing a route that is not there answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "400" "the route that is not there is reported"
fun_assert_json "${E2E_HTTP_BODY}" ".description | length > 0" "true" \
    "the answer says what went wrong"


# --- an apisix instance that is not there ----------------------------------------
# the instance points at a port nothing listens on, the app cannot reach apisix
fun_api_post_form "/api/inst/update" \
    "u=update&id=${E2E_INSTID}&name=default&url=http://127.0.0.1:19999&apiKey=${APISIX_API_KEY}"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "pointing the instance at nothing answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "pointing the instance at nothing returns a successful result"

fun_api_get "/api/route?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the routes answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "400" "the routes cannot be listed without apisix"
fun_assert_json "${E2E_HTTP_BODY}" ".description | length > 0" "true" \
    "the answer says that apisix is not there"

# the instance points at the apisix of the stack again
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack again"
fi

fun_api_get "/api/route?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the routes answers 200 again"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the routes can be listed again"


# --- a kind of resource the app does not know -------------------------------------
fun_api_get "/api/nonsense/yaml"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "asking for a kind the app does not know answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "400" "the kind the app does not know is refused"

# the app is still there
fun_api_get "/api/plugin"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the app answers after the kind it does not know"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the app still works after the kind it does not know"


fun_assert_summary
