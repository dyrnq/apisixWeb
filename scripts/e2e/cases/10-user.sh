#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 10 - the users of the application
#
# The user table is the one the application authenticates against: the
# password is stored as a bcrypt hash, the login takes it base64 encoded
# twice and neither the list nor the detail ever shows the hash.
#
# The case writes a user, logs in as it, changes its password and removes it
# again. The columns it touches are the ones the backends disagree about -
# the hash is a varchar(512) in every dialect, but the way the orm writes it
# and the way the paged query reads it back is not.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="10-user"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

user_id="e2e-user-01"
user_name="e2e-user-01"
user_email="e2e-user@example.com"
user_phone="13000000000"
user_pass="e2e-user-pass"
user_pass_new="e2e-user-pass-new"

# the hash is never shown, the list and the detail show this instead
user_pass_mask="**********************"


# --- how many rows does the table hold --------------------------------------
fun_api_get "/api/user?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the users answers 200"
total_before=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total // 0' 2>/dev/null || echo 0)

# a row of an earlier run would make the insert below fail
fun_api_get "/api/user/get?id=${user_id}"
if [ "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.id // ""' 2>/dev/null || echo "")" = "${user_id}" ]; then
    fun_api_post_form_encoded "/api/user/del?id=${user_id}"
fi


# --- write a user -----------------------------------------------------------
# the password is sent base64 encoded twice, like the login does
fun_api_post_form_encoded "/api/user/add" \
    "id=${user_id}" \
    "name=${user_name}" \
    "pass=$(fun_b64x2 "${user_pass}")" \
    "email=${user_email}" \
    "phone=${user_phone}"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "adding a user answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "adding a user returns a successful result"


# --- read it back with a paged query ----------------------------------------
fun_api_get "/api/user?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the users answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data | type" "array" "listing the users returns a list"

total_after=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total // 0' 2>/dev/null || echo 0)
fun_assert_eq "$((total_before + 1))" "${total_after}" "the paged query counts the new user"

# the hash of the new user is masked, the row of the user is picked by its id
# because the list is not ordered
masked=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r --arg id "${user_id}" \
    '.data[] | select(.id == $id) | .pass' 2>/dev/null || echo "")
fun_assert_eq "${user_pass_mask}" "${masked}" "the list does not show the hash of the password"

listed=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r --arg id "${user_id}" \
    '.data[] | select(.id == $id) | .name' 2>/dev/null || echo "")
fun_assert_eq "${user_name}" "${listed}" "the list carries the name of the new user"


# --- read it back by its id -------------------------------------------------
fun_api_get "/api/user/get?id=${user_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading a user answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "${user_id}" "the user keeps its id"
fun_assert_json "${E2E_HTTP_BODY}" ".data.name" "${user_name}" "the user keeps its name"
fun_assert_json "${E2E_HTTP_BODY}" ".data.email" "${user_email}" "the user keeps its email"
fun_assert_json "${E2E_HTTP_BODY}" ".data.pass" "${user_pass_mask}" \
    "the detail does not show the hash of the password either"


# --- the new account can log in ---------------------------------------------
token=$(fun_token_for "${user_name}" "${user_pass}")
fun_assert_ne "" "${token}" "the new user can log in"

# and its token is accepted by the api
saved_token="${E2E_TOKEN}"
E2E_TOKEN="${token}"
fun_api_get "/api/user?page=1&limit=1"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the token of the new user is accepted"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "the new user may read the api"
E2E_TOKEN="${saved_token}"


# --- change the password ----------------------------------------------------
fun_api_post_form_encoded "/api/user/changePass" \
    "id=${user_id}" \
    "newPass=$(fun_b64x2 "${user_pass_new}")"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "changing the password answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "changing the password returns a successful result"

old_token=$(fun_token_for "${user_name}" "${user_pass}")
fun_assert_eq "" "${old_token}" "the old password does not work any more"

new_token=$(fun_token_for "${user_name}" "${user_pass_new}")
fun_assert_ne "" "${new_token}" "the new password works"


# --- remove it again --------------------------------------------------------
fun_api_post_form_encoded "/api/user/del?id=${user_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing a user answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing a user returns a successful result"

fun_api_get "/api/user/get?id=${user_id}"
# a backend that does not know the row answers with an empty object, one that
# knows it answers with a null - the id is missing in both cases
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "null" "the user is gone"

gone_token=$(fun_token_for "${user_name}" "${user_pass_new}")
fun_assert_eq "" "${gone_token}" "the removed user cannot log in any more"

fun_api_get "/api/user?page=1&limit=10"
total_final=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.total // 0' 2>/dev/null || echo 0)
fun_assert_eq "${total_before}" "${total_final}" "the table holds the same number of rows as before"


fun_assert_summary
