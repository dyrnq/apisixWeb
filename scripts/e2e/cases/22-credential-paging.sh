#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 22 - the paging of the credentials
#
# The credentials of a consumer are a list of their own in apisix, so they are
# paged there - the app has to pass the paging on instead of answering with
# the whole list on every page.
#
# The case gives a consumer more than ten credentials, so there is more than
# one page to walk through, and it asks for the list with a consumer and
# without one.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="22-credential-paging"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

# the case reads the resources of apisix, so the instance has to point at the
# apisix of the stack
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack"
    fun_assert_summary
    exit 1
fi

consumer="e2e-page-consumer"
credential_count=12
credential_ids=()

# --- clean up what an earlier run left behind --------------------------------
for i in $(seq -w 1 "${credential_count}"); do
    fun_api_post_json "/api/credential/del" \
        "$(jq -nc --arg id "${consumer}/e2e-page-cred-${i}" '{id:[$id]}')"
done
fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "${consumer}" '{id:[$id]}')"


# --- the consumer with its credentials ----------------------------------------
fun_api_post_json "/api/consumer/put" \
    "$(jq -nc --arg id "${consumer}" --arg raw "{\"username\":\"${consumer}\"}" '{id:$id, rawData:$raw}')"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting the consumer answers 200"

# more than ten of them, so the list has a second page
for i in $(seq -w 1 "${credential_count}"); do
    id="e2e-page-cred-${i}"
    credential_ids+=("${id}")
    fun_api_post_json "/api/credential/put" \
        "$(jq -nc --arg username "${consumer}" --arg id "${id}" \
            --arg raw "{\"name\":\"${id}\",\"plugins\":{\"basic-auth\":{\"username\":\"e2e-user-${i}\",\"password\":\"e2e-pass\"}}}" \
            '{username:$username, id:$id, rawData:$raw}')"
done

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "putting the credentials answers 200"


# --- the first page of a consumer ---------------------------------------------
fun_api_get "/api/credential?username=${consumer}&page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the credentials of a consumer answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the credentials returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".total" "${credential_count}" \
    "the list knows about every credential of the consumer"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "10" "the first page holds ten credentials"

first_page_ids=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '[.data[].id] | join(",")' 2>/dev/null || echo "")


# --- the second page of a consumer --------------------------------------------
fun_api_get "/api/credential?username=${consumer}&page=2&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the second page answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "2" \
    "the second page holds the credentials that did not fit on the first one"
fun_assert_ne "${first_page_ids}" "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '[.data[].id] | join(",")' 2>/dev/null || echo "")" \
    "the second page holds other credentials than the first one"


# --- a page behind the last one -----------------------------------------------
fun_api_get "/api/credential?username=${consumer}&page=3&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "asking for a page behind the last one answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "0" "the page behind the last one is empty"


# --- without a consumer --------------------------------------------------------
# the credentials of every consumer are collected - the list still has to be a
# page and not the whole list
fun_api_get "/api/credential?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the credentials of every consumer answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the credentials returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "10" "the list without a consumer is a page too"
fun_assert_gt "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total' 2>/dev/null || echo 0)" "10" \
    "the list without a consumer knows about more than one page"

# the credentials of the consumer are part of the list
fun_api_get "/api/credential?username=${consumer}&page=1&limit=500"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the credentials with a page size of 500 answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "a page size of 500 does not put an error into the answer"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "${credential_count}" \
    "a page size of 500 holds every credential of the consumer"


# --- a page size that is too small for apisix ---------------------------------
# apisix answers a 400 below ten, the app has to keep it inside the range
# apisix accepts
fun_api_get "/api/credential?username=${consumer}&page=1&limit=1"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "a page size of 1 answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "a page size of 1 does not put an error into the answer"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "10" "a page size of 1 is clamped up to ten"


# --- the list of the consumers for the pages -----------------------------------
fun_api_get "/api/consumer/dropdown"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "asking for the consumers answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "asking for the consumers returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" \
    "[.data[] | select(.id == \"${consumer}\") | .id] | join(\",\")" "${consumer}" \
    "the consumer of the credentials is in the list"


# --- clean up ----------------------------------------------------------------
for id in "${credential_ids[@]}"; do
    fun_api_post_json "/api/credential/del" \
        "$(jq -nc --arg id "${consumer}/${id}" '{id:[$id]}')"
done

fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "${consumer}" '{id:[$id]}')"

fun_api_get "/api/credential?page=1&limit=500"
fun_assert_json "${E2E_HTTP_BODY}" \
    "[.data[] | select((.id // \"\") | startswith(\"e2e-page-cred-\"))] | length" "0" \
    "the credentials of the consumer are gone"

fun_assert_summary
