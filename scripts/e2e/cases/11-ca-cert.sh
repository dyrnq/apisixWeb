#!/usr/bin/env bash
# shellcheck disable=SC2086
# shellcheck disable=SC2016

# ---------------------------------------------------------------------------
# case 11 - the certificate authorities and the certificates of the app
#
# The ca table holds the self signed authorities of the application, the cert
# table holds the certificates it issued. A certificate with approach=3 (the
# private ca) is signed by the authority its ca_id points at and is pushed
# into apisix as an ssl object.
#
# The case walks the whole chain: it creates an authority, issues a
# certificate with it, looks at the certificate with openssl to see who signed
# it, checks that the authority cannot be removed while the certificate still
# points at it and removes both at the end.
#
# The columns it touches are the ones the backends disagree about - the
# certificate and the key of an authority are a CLOB in h2 and sqlite and a
# TEXT in mysql and postgresql.
# ---------------------------------------------------------------------------

set -euo pipefail

E2E_CASE_NAME="11-ca-cert"

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" > /dev/null 2>&1 && pwd -P)
# shellcheck source=../lib.sh
. "${SCRIPT_DIR}/../lib.sh"

if ! fun_login; then
    fun_assert_fail "login as ${E2E_USER}"
    fun_assert_summary
    exit 1
fi

# the case pushes a certificate into apisix, so the instance has to point at
# the apisix of the stack
if ! fun_ensure_instance; then
    fun_assert_fail "point the apisix instance at the stack"
    fun_assert_summary
    exit 1
fi

ca_id="e2e-ca-01"
ca_title="e2e-ca"
ca_subject="CN=e2e-ca"
cert_id="e2e-cert-01"
cert_domain="e2e.example.com"
cert_subject="CN=e2e.example.com"

# the ssl of a certificate is stored under the sha256 of its domain
ssl_id=$(printf '%s' "${cert_domain}" | sha256sum | cut -d' ' -f1)

work_dir="${E2E_TMP_DIR}/case-11"
mkdir -p "${work_dir}"
cert_file="${work_dir}/cert.pem"


# --- clean up what an earlier run left behind --------------------------------
fun_api_post_form_encoded "/api/cert/del?id=${cert_id}"
fun_api_post_form_encoded "/api/ca/del?id=${ca_id}"
fun_api_post_json "/api/ssl/del" "$(jq -nc --arg id "${ssl_id}" '{id:[$id]}')"


# --- the certificate authority ----------------------------------------------
fun_api_post_form_encoded "/api/ca/add" \
    "id=${ca_id}" \
    "title=${ca_title}" \
    "subject=${ca_subject}"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "adding a certificate authority answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "adding a certificate authority works"

fun_api_get "/api/ca?page=1&limit=10"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "listing the certificate authorities answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${ca_id}" \
    "the new authority is in the list"

# the certificate and the key of an authority are never shown
ca_cert=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r --arg id "${ca_id}" \
    '.data[] | select(.id == $id) | .cert' 2>/dev/null || echo "")
fun_assert_eq "***" "${ca_cert}" "the list does not show the certificate of the authority"
ca_key=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r --arg id "${ca_id}" \
    '.data[] | select(.id == $id) | .key' 2>/dev/null || echo "")
fun_assert_eq "***" "${ca_key}" "the list does not show the key of the authority"

ca_not_after=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r --arg id "${ca_id}" \
    '.data[] | select(.id == $id) | .notAfter // "null"' 2>/dev/null || echo "null")
fun_assert_ne "null" "${ca_not_after}" "the authority knows when it expires"

fun_api_get "/api/ca/dropdown"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the dropdown of the authorities answers 200"
fun_assert_json_contains "${E2E_HTTP_BODY}" "[.data[].id]" "${ca_id}" \
    "the new authority is in the dropdown"


# --- a certificate signed by that authority ----------------------------------
# issue=1 asks the application to sign it right away, approach=3 is the
# private ca and caId points at the authority above
fun_api_post_form_encoded "/api/cert/add" \
    "id=${cert_id}" \
    "domain=${cert_domain}" \
    "subject=${cert_subject}" \
    "approach=3" \
    "encryption=1" \
    "caId=${ca_id}" \
    "issue=1"

fun_assert_eq "200" "${E2E_HTTP_STATUS}" "adding a certificate answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "adding a certificate returns a successful result"


# --- the certificate reached apisix ------------------------------------------
fun_apisix_get "/ssls/${ssl_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "the certificate reached the apisix admin api"
fun_assert_json "${E2E_HTTP_BODY}" ".value.snis[0]" "${cert_domain}" \
    "apisix stored the domain of the certificate"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".value.cert" "BEGIN CERTIFICATE" \
    "apisix stored the certificate itself"


# --- the row of the certificate ----------------------------------------------
fun_api_get "/api/cert/get?id=${cert_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading a certificate answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".data.id" "${cert_id}" "the certificate keeps its id"
fun_assert_json "${E2E_HTTP_BODY}" ".data.domain" "${cert_domain}" "the certificate keeps its domain"
fun_assert_json "${E2E_HTTP_BODY}" ".data.caId" "${ca_id}" "the certificate points at the authority"
fun_assert_json "${E2E_HTTP_BODY}" ".data.cert" "***" "the detail does not show the certificate"

cert_not_after=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.notAfter // "null"' 2>/dev/null || echo "null")
fun_assert_ne "null" "${cert_not_after}" "the certificate knows when it expires"


# --- the certificate really was signed by the authority ----------------------
# the view endpoint is the only one that hands out the certificate itself
fun_api_get "/api/cert/view?id=${cert_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "reading the certificate of a certificate answers 200"

cert_pem=$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.data.cert // ""' 2>/dev/null || echo "")
fun_assert_contains "${cert_pem}" "BEGIN CERTIFICATE" "the view endpoint returns the certificate"

printf '%s\n' "${cert_pem}" > "${cert_file}"

issuer=$(openssl x509 -in "${cert_file}" -noout -issuer 2>/dev/null || echo "")
fun_assert_contains "${issuer}" "${ca_subject}" "the certificate was signed by the authority"

subject_alt=$(openssl x509 -in "${cert_file}" -noout -text 2>/dev/null || echo "")
fun_assert_contains "${subject_alt}" "DNS:${cert_domain}" "the certificate carries the domain"


# --- the authority cannot go while the certificate points at it -------------
fun_api_post_form_encoded "/api/ca/del?id=${ca_id}"
fun_assert_ne "200" "$(printf '%s' "${E2E_HTTP_BODY}" | jq -r '.code' 2>/dev/null || echo "")" \
    "the authority cannot be removed while the certificate points at it"
fun_assert_json_contains "${E2E_HTTP_BODY}" ".description" "association" \
    "the answer says that the authority is still in use"


# --- remove the certificate, then the authority ------------------------------
fun_api_post_form_encoded "/api/cert/del?id=${cert_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing a certificate answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing a certificate returns a successful result"

fun_api_post_form_encoded "/api/ca/del?id=${ca_id}"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the authority answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the authority returns a successful result"


# --- the ssl of the certificate goes with it ---------------------------------
fun_api_post_json "/api/ssl/del" "$(jq -nc --arg id "${ssl_id}" '{id:[$id]}')"
fun_assert_eq "200" "${E2E_HTTP_STATUS}" "removing the ssl answers 200"
fun_assert_json "${E2E_HTTP_BODY}" ".code" "200" "removing the ssl returns a successful result"

fun_apisix_get "/ssls/${ssl_id}"
fun_assert_eq "404" "${E2E_HTTP_STATUS}" "the ssl is gone from the apisix admin api"


fun_assert_summary
