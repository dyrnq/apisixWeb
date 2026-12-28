#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 21 - the paging of the list endpoints
#
# APISIX refuses a page_size outside [10, 500] with a 400, and it drops the
# paging silently when one of the two paging parameters is missing. The app
# has to keep the parameters inside the range apisix accepts - otherwise the
# list of every page of the app breaks as soon as somebody picks a page size
# that is out of range.
#
# The case creates a handful of consumers, so there is more than one page to
# walk through, and it asks for the list with the paging parameters the pages
# of the app use - and with the ones that are out of range.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="21-paging"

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

consumer_count=12
consumer_ids=()

# --- clean up what an earlier run left behind --------------------------------
for i in $(seq -w 1 "${consumer_count}"); do
    fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "e2e-page-${i}" '{id:[$id]}')"
done

# --- create the consumers ----------------------------------------------------
# more than ten of them, so the list has a second page
for i in $(seq -w 1 "${consumer_count}"); do
    id="e2e-page-${i}"
    consumer_ids+=("${id}")
    fun_api_post_json "/api/consumer/put" \
        "$(jq -nc --arg id "${id}" --arg raw "{\"username\":\"${id}\"}" '{id:$id, rawData:$raw}')"
done

fun_apisix_get "/consumers"
fun_assert_gt "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total' 2>/dev/null || echo 0)" "10" \
    "apisix holds more than one page of consumers"


# --- the first page ----------------------------------------------------------
fun_api_get "/api/consumer?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the consumers answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the consumers returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "10" "the first page holds ten consumers"
fun_assert_gt "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total' 2>/dev/null || echo 0)" "10" \
    "the list knows about more than one page"

first_page_ids=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '[.data[].username] | join(",")' 2>/dev/null || echo "")


# --- the second page ---------------------------------------------------------
fun_api_get "/api/consumer?page=2&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the second page answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length >= 2" "true" \
    "the second page holds the consumers that did not fit on the first one"
fun_assert_ne "${first_page_ids}" "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '[.data[].username] | join(",")' 2>/dev/null || echo "")" \
    "the second page holds other consumers than the first one"


# --- a page size that is too big for apisix ----------------------------------
# 1000 is what the pages of the app used to offer - apisix answers a 400 for
# it, the app has to keep it inside the range apisix accepts
#
# the app answers with the status 200 even when it puts an error into the
# body, so the code of the result is what tells the two apart
fun_api_get "/api/consumer?page=1&limit=1000"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "a page size of 1000 answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "a page size of 1000 does not put an error into the answer"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length <= 500" "true" \
    "the page size is clamped to what apisix accepts"


# --- a page size that is too small for apisix --------------------------------
# apisix answers a 400 below ten as well
fun_api_get "/api/consumer?page=1&limit=1"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "a page size of 1 answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "a page size of 1 does not put an error into the answer"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "10" "a page size of 1 is clamped up to ten"


# --- a page size that is not a number ----------------------------------------
fun_api_get "/api/consumer?page=1&limit=abc"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "a page size that is not a number answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "a page size that is not a number does not put an error into the answer"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "10" "a page size that is not a number falls back to ten"


# --- no paging parameters at all ---------------------------------------------
# apisix drops the paging when one of the two parameters is missing, the app
# always sends both of them
fun_api_get "/api/consumer"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the consumers without paging answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data | length" "10" "the list without paging holds the first page"
fun_assert_json "${E2E_HTTP_BODY}" "[.data[].username] | join(\",\")" "${first_page_ids}" \
    "the list without paging starts at the first consumer"


# --- a page number below one -------------------------------------------------
fun_api_get "/api/consumer?page=0&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "a page number of 0 does not break the list"
fun_assert_json "${E2E_HTTP_BODY}" "[.data[].username] | join(\",\")" "${first_page_ids}" \
    "a page number of 0 shows the first page"


# --- clean up ----------------------------------------------------------------
for id in "${consumer_ids[@]}"; do
    fun_api_post_json "/api/consumer/del" "$(jq -nc --arg id "${id}" '{id:[$id]}')"
done

fun_assert_summary
