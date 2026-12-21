#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 01 - authentication
#
# Proves that the jwt guard of apisixWeb actually guards: no token means no
# api access and a redirect on the admin pages, and the seeded admin account
# can exchange its credentials for a token.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="01-auth"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"


# --- unauthenticated requests are rejected ----------------------------------
status=$(curl -s -o /dev/null -w '%{http_code}' "${APISIXWEB_URL}/api/route" || true)
fun_assert_eq "401" "${status}" "/api/route without a token is rejected with 401"

status=$(curl -s -o /dev/null -w '%{http_code}' "${APISIXWEB_URL}/admin" || true)
fun_assert_eq "302" "${status}" "/admin without a token redirects to the login page"


# --- a wrong password is refused --------------------------------------------
body=$(curl -s -X POST "${APISIXWEB_URL}/token/getToken" \
    --data-urlencode "name=$(fun_b64x2 "${E2E_USER}")" \
    --data-urlencode "pass=$(fun_b64x2 "not-the-password")" || true)
fun_assert_json "${body}" ".code" "400" "a wrong password is refused"


# --- the seeded admin account gets a token ----------------------------------
if fun_login; then
    fun_assert_ok "the seeded account '${E2E_USER}' can log in"
else
    fun_assert_fail "the seeded account '${E2E_USER}' can log in"
    fun_assert_summary
    exit 1
fi

fun_assert_eq "3" "$(printf '%s' "${E2E_TOKEN}" | awk -F. '{print NF}')" \
    "the login returns a jwt made of three parts"


# --- the token opens the api ------------------------------------------------
#
# The seeded instance still points at an address that does not exist here, so
# the api answers with a failure body. What matters here is that the guard let
# the request through, case 02 repoints the instance and checks the rest.
fun_api_get "/api/route?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "/api/route answers 200 with a token"
fun_assert_ne "401" "${E2E_HTTP_STATUS}" "/api/route is not rejected any more"
fun_assert_json "${E2E_HTTP_BODY}" ".code | type" "number" "/api/route answers with a result"


fun_assert_summary
