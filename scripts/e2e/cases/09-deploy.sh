#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 09 - the database of the application itself
#
# The other cases talk to apisix, the routes and the services live in etcd.
# The tables of the application - user, inst, ca, cert, manifest, deploy -
# are the ones a backend has to support, the dialect of the migrations and
# the dialect of the orm are picked by the backend.
#
# This case works on the deploy table: it writes a row, reads it back with a
# paged query, reads it by its id, updates it and removes it again. The
# columns it touches are the ones the backends disagree about - the content
# is a CLOB in h2 and sqlite and a TEXT in mysql and postgresql, the times
# are TIMESTAMP columns, which mysql 5.7 only accepts with an explicit NULL.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="09-deploy"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

deploy_id="e2e-deploy-01"
deploy_title="e2e deploy"
deploy_content="kind: Route
id: e2e-deploy-route
name: e2e deploy route
uri: /e2e-deploy
methods: [GET]
"
deploy_title_new="e2e deploy renamed"
deploy_content_new="kind: Route
id: e2e-deploy-route
name: e2e deploy route renamed
uri: /e2e-deploy-renamed
methods: [GET]
"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi


# --- how many rows does the table hold --------------------------------------
fun_api_get "/api/deploy?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the deploy list answers 200"
total_before=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total // 0' 2>/dev/null || echo 0)

# a row of an earlier run would make the insert below fail
fun_api_get "/api/deploy/get?id=${deploy_id}"
if [ "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.id // ""' 2>/dev/null || echo "")" = "${deploy_id}" ]; then
    fun_api_post_form_encoded "/api/deploy/del?id=${deploy_id}"
fi


# --- write a row ------------------------------------------------------------
fun_api_post_form_encoded "/api/deploy/add" \
    "id=${deploy_id}" \
    "title=${deploy_title}" \
    "content=${deploy_content}"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "adding a deploy answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "adding a deploy returns a successful result"


# --- read it back with a paged query ----------------------------------------
fun_api_get "/api/deploy?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the deploys answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "listing the deploys returns a successful result"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "array" "listing the deploys returns a list"

total_after=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total // 0' 2>/dev/null || echo 0)
fun_assert_eq "$((total_before + 1))" "${total_after}" "the paged query counts the new row"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${deploy_id}" "the new row is in the list"


# --- read it back by its id -------------------------------------------------
fun_api_get "/api/deploy/get?id=${deploy_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading a deploy answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "${deploy_id}" "the row keeps its id"
fun_assert_json "${E2E_HTTP_BODY}" ".data.title" "${deploy_title}" "the row keeps its title"
fun_assert_json "${E2E_HTTP_BODY}" ".data.state" "0" "a new row is not deployed yet"
fun_assert_json "${E2E_HTTP_BODY}" ".data.instId" "${E2E_INSTID}" "the row belongs to the current apisix instance"

# the content is a CLOB in h2 and sqlite and a TEXT in mysql and postgresql,
# the whitespace at the end of it is cut off on both sides of the comparison
content_actual=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.content // ""' 2>/dev/null || echo "")
fun_assert_eq "$(fun_trim_end "${deploy_content}")" "$(fun_trim_end "${content_actual}")" \
    "the row keeps its content"

insert_time=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.insertTime // "null"' 2>/dev/null || echo "null")
fun_assert_ne "null" "${insert_time}" "the row carries the time it was created"
update_time=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.updateTime // "null"' 2>/dev/null || echo "null")
fun_assert_ne "null" "${update_time}" "the row carries the time it was updated"


# --- change it --------------------------------------------------------------
# every field of the row is sent, so the update does not depend on how the
# orm treats the fields that are left out
fun_api_post_form_encoded "/api/deploy/update" \
    "id=${deploy_id}" \
    "title=${deploy_title_new}" \
    "content=${deploy_content_new}" \
    "state=0"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "updating a deploy answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "updating a deploy returns a successful result"

fun_api_get "/api/deploy/get?id=${deploy_id}"
fun_assert_json "${E2E_HTTP_BODY}" ".data.title" "${deploy_title_new}" "the row carries the new title"
fun_assert_json "${E2E_HTTP_BODY}" ".data.state" "0" "the row is still not deployed"

content_actual=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.content // ""' 2>/dev/null || echo "")
fun_assert_eq "$(fun_trim_end "${deploy_content_new}")" "$(fun_trim_end "${content_actual}")" \
    "the row carries the new content"


# --- remove it again --------------------------------------------------------
fun_api_post_form_encoded "/api/deploy/del?id=${deploy_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing a deploy answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing a deploy returns a successful result"

fun_api_get "/api/deploy/get?id=${deploy_id}"
# a backend that does not know the row answers with an empty object, one
# that knows it answers with a null - the id is missing in both cases
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "null" "the row is gone"

fun_api_get "/api/deploy?page=1&limit=10"
total_final=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total // 0' 2>/dev/null || echo 0)
fun_assert_eq "${total_before}" "${total_final}" "the table holds the same number of rows as before"
fun_assert_not_contains "${E2E_HTTP_BODY}" "${deploy_id}" "the removed row is not in the list any more"


fun_assert_summary
