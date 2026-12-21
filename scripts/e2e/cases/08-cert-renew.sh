#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 08 - the renewal task
#
# The task that renews the certificates runs once a night. It has to pick the
# certificates that are about to expire - and only those - and it has to write
# the renewed certificate back into the database. If the expiry date stays the
# old one in the database, the next night renews everything again.
#
# The stack runs the task every few seconds, see stack.sh.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="08-cert-renew"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

near_id="e2e-cert-near"
far_id="e2e-cert-far"
near_domain="e2e-near.example.com"
far_domain="e2e-far.example.com"

now_ms=$(date +%s%3N)
# expires in 2 days -> the task has to renew it
near_exp=$((now_ms + 2 * 24 * 60 * 60 * 1000))
# expires in 30 days -> the task has to leave it alone
far_exp=$((now_ms + 30 * 24 * 60 * 60 * 1000))


# --- two certificates with the automatic renewal switched on -----------------
#
# approach=3 is the private ca (self signed), it needs no acme account
fun_api_post_form "/api/cert/add" \
    "id=${near_id}&domain=${near_domain}&subject=CN=${near_domain}&approach=3&encryption=1&renew=1&notAfter=${near_exp}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "adding the certificate that expires soon answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "adding the certificate that expires soon works"

fun_api_post_form "/api/cert/add" \
    "id=${far_id}&domain=${far_domain}&subject=CN=${far_domain}&approach=3&encryption=1&renew=1&notAfter=${far_exp}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "adding the certificate that expires late answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "adding the certificate that expires late works"


# --- wait for the task to do its round --------------------------------------
near_after="${near_exp}"
waited=0
while [ "${waited}" -lt 90 ]; do
    fun_api_get "/api/cert/get?id=${near_id}"
    near_after=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.notAfter // empty' 2>/dev/null || echo "")
    if [ -n "${near_after}" ] && [ "${near_after}" != "${near_exp}" ]; then
        break
    fi
    sleep 2
    waited=$((waited + 2))
done


# --- the certificate that expires soon was renewed ---------------------------
fun_assert_ne "${near_exp}" "${near_after}" "the certificate that expires soon was renewed"
fun_assert_gt "${near_after}" "$((now_ms + 365 * 24 * 60 * 60 * 1000))" \
    "the renewed certificate is valid for years"

# the renewed certificate also has to be in apisix, the id is the sha256 of the
# domain
near_ssl_id=$(printf '%s' "${near_domain}" | sha256sum | cut -d' ' -f1)
fun_apisix_get "/ssls/${near_ssl_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the renewed certificate reached apisix"
fun_assert_json "${E2E_HTTP_BODY}" ".value.snis[0]" "${near_domain}" \
    "apisix stored the renewed certificate"


# --- the certificate that expires late was left alone ------------------------
fun_api_get "/api/cert/get?id=${far_id}"
far_after=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.notAfter // empty' 2>/dev/null || echo "")
fun_assert_eq "${far_exp}" "${far_after}" "the certificate that expires late was not renewed"


fun_assert_summary
