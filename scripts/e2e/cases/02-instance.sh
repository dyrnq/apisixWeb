#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 02 - apisix instance management
#
# The instance shipped with the database points at 192.168.66.100:9180, a
# machine that does not exist in a ci runner. Every other case depends on the
# instance being repointed at the apisix of the e2e stack, so the repointing
# itself is what this case verifies.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="02-instance"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi


# --- the seeded instance is the one we are going to move --------------------
fun_api_get "/api/inst?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the instance list answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the instance list returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".total" "1" "the database holds exactly one apisix instance"

fun_api_post_json "/api/inst/get" "$(jq -nc --arg id "${E2E_INSTID}" '{id:$id}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading the instance answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "${E2E_INSTID}" "the instance keeps its id"
fun_assert_json "${E2E_HTTP_BODY}" ".data.url" "http://192.168.66.100:9180" \
    "the instance still points at the address it was seeded with"


# --- repoint it at the apisix of the e2e stack ------------------------------
# the update endpoint binds a form encoded body onto the Inst bean
fun_api_post_form "/api/inst/update" \
    "u=update&id=${E2E_INSTID}&name=default&url=${APISIX_ADMIN_ROOT}&apiKey=${APISIX_API_KEY}"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the instance update answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the instance update returns a successful result"

fun_api_post_json "/api/inst/get" "$(jq -nc --arg id "${E2E_INSTID}" '{id:$id}')"
fun_assert_json "${E2E_HTTP_BODY}" ".data.url" "${APISIX_ADMIN_ROOT}" \
    "the instance now points at the apisix of the e2e stack"
fun_assert_json "${E2E_HTTP_BODY}" ".data.apiKey" "${APISIX_API_KEY}" \
    "the instance now carries the admin key of the e2e stack"

# with a working instance the api can finally reach apisix
fun_api_get "/api/route?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the routes answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the routes returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "array" "listing the routes returns a list of routes"


fun_assert_summary
